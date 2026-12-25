function Push-DBCacheMFASignInMethods {
    <#
    .SYNOPSIS
        Looks up one part of a tenant's users for the MFASignInMethods cache

    .DESCRIPTION
        Reads each user's authentication methods (types only) and sign-in preferences, and stores the same
        fields the registration report gives a P1 tenant. The first part replaces the previous lookup; later
        parts append to it.

    .FUNCTIONALITY
        Entrypoint
    #>
    [CmdletBinding()]
    param($Item)

    $TenantFilter = [string]$Item.TenantFilter
    try {
        $Requests = foreach ($Id in @($Item.UserIds)) {
            @{ id = "m|$Id"; method = 'GET'; url = "users/$Id/authentication/methods" }
            @{ id = "p|$Id"; method = 'GET'; url = "users/$Id/authentication/signInPreferences" }
        }
        $Responses = @{}
        foreach ($Response in @(New-GraphBulkRequest -Requests @($Requests) -tenantid $TenantFilter -Version 'beta')) {
            $Responses[[string]$Response.id] = $Response
        }

        $CheckedAt = (Get-Date).ToUniversalTime().ToString('o')
        $Unknown = 0
        $Rows = foreach ($Id in @($Item.UserIds)) {
            $MethodsResponse = $Responses["m|$Id"]
            if ([int]$MethodsResponse.status -ne 200) { $Unknown++; continue }

            $Methods = [System.Collections.Generic.List[string]]::new()
            $HasPhone = $false
            $HasOtherMfa = $false
            foreach ($Method in @($MethodsResponse.body.value)) {
                # Same names as the registration report's methodsRegistered
                $Name = switch ([string]$Method.'@odata.type') {
                    '#microsoft.graph.microsoftAuthenticatorAuthenticationMethod' { 'microsoftAuthenticatorPush' }
                    '#microsoft.graph.phoneAuthenticationMethod' {
                        switch ([string]$Method.phoneType) { 'alternateMobile' { 'alternateMobilePhone' } 'office' { 'officePhone' } default { 'mobilePhone' } }
                    }
                    '#microsoft.graph.softwareOathAuthenticationMethod' { 'softwareOneTimePasscode' }
                    '#microsoft.graph.hardwareOathAuthenticationMethod' { 'hardwareOneTimePasscode' }
                    '#microsoft.graph.fido2AuthenticationMethod' { 'fido2SecurityKey' }
                    '#microsoft.graph.windowsHelloForBusinessAuthenticationMethod' { 'windowsHelloForBusiness' }
                    '#microsoft.graph.platformCredentialAuthenticationMethod' { 'macOsSecureEnclaveKey' }
                    '#microsoft.graph.emailAuthenticationMethod' { 'email' }
                    '#microsoft.graph.temporaryAccessPassAuthenticationMethod' { 'temporaryAccessPass' }
                    default { $null }
                }
                if (-not $Name -or $Methods.Contains($Name)) { continue }
                $Methods.Add($Name)
                if ($Name -in 'mobilePhone', 'alternateMobilePhone', 'officePhone') { $HasPhone = $true }
                elseif ($Name -notin 'email', 'temporaryAccessPass') { $HasOtherMfa = $true }
            }

            $DefaultMethod = $null
            $PreferenceResponse = $Responses["p|$Id"]
            if ([int]$PreferenceResponse.status -eq 200) {
                $Preference = $PreferenceResponse.body
                $DefaultMethod = if ($Preference.isSystemPreferredAuthenticationMethodEnabled -eq $true -and $Preference.systemPreferredAuthenticationMethod -and $Preference.systemPreferredAuthenticationMethod -ne 'none') {
                    [string]$Preference.systemPreferredAuthenticationMethod
                } elseif ($Preference.userPreferredMethodForSecondaryAuthentication -and $Preference.userPreferredMethodForSecondaryAuthentication -ne 'none') {
                    [string]$Preference.userPreferredMethodForSecondaryAuthentication
                }
            }

            [PSCustomObject]@{
                id               = [string]$Id
                MFARegistration  = $HasPhone -or $HasOtherMfa
                MFAMethods       = @($Methods)
                DefaultMethod    = $DefaultMethod
                PhoneMFA         = if ($HasPhone -and -not $HasOtherMfa) { 'Phone only' } elseif ($HasPhone -and $DefaultMethod -match '^(sms|voice)') { 'Phone preferred' } else { 'Not affected' }
                MethodsCheckedAt = $CheckedAt
            }
        }

        if ($Item.First -eq $true) {
            # A new lookup replaces the previous one, so users who left do not linger
            Add-CIPPDbItem -TenantFilter $TenantFilter -Type 'MFASignInMethods' -Data @($Rows) -RunId $Item.ScanId -ClearOnEmpty -AddCount
        } else {
            Add-CIPPDbItem -TenantFilter $TenantFilter -Type 'MFASignInMethods' -Data @($Rows) -RunId $Item.ScanId -Append -AddCount
        }
        if ($Unknown -gt 0) {
            Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message "MFA methods lookup: $Unknown of $(@($Item.UserIds).Count) users could not be read and stay blank in the MFA report until the next lookup" -sev Warning
        }
    } catch {
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message "MFA methods lookup: part failed, its users stay blank in the MFA report until the next lookup: $($_.Exception.Message)" -sev Error -LogData (Get-CippException -Exception $_)
    }
    return @()
}
