function Invoke-CIPPBaselineOauthConsent {
    <#
    .SYNOPSIS
        OauthConsent executor: builds the CIPP consent policy and routes user consent
        through it.
    .DESCRIPTION
        Creates the cipp-consent-policy when the tenant has none, adds only the missing
        includes (the POSTs are add-only), adds Microsoft Graph's missing low permission
        classifications when low-risk consent is allowed, then hands the default user role
        ManagePermissionGrantsForSelf.cipp-consent-policy. The role's other entries
        (ManagePermissionGrantsForOwnedResource.*, Teams resource-specific consent) are kept.
        Everything DELEGATED - the authorization policy write returns 403 app-only.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        $Remediate,
        $TenantFilter,
        $Current
    )

    $PolicyUri = 'https://graph.microsoft.com/beta/policies/permissionGrantPolicies'
    if ($Current.policyExists -ne $true) {
        $Existing = @(New-GraphGetRequest -uri "$PolicyUri/" -tenantid $TenantFilter) | Where-Object { $_.id -eq 'cipp-consent-policy' }
        if (-not $Existing) {
            $null = New-GraphPostRequest -tenantid $TenantFilter -uri $PolicyUri -type POST -body '{ "id":"cipp-consent-policy", "displayName":"Application Consent Policy", "description":"This policy controls the current application consent policies."}' -ContentType 'application/json'
        }
    }

    foreach ($Key in @($Current.missingIncludes)) {
        $Body = switch ("$Key") {
            'delegated|low|verified' { @{ permissionType = 'delegated'; permissionClassification = 'low'; clientApplicationsFromVerifiedPublisherOnly = $true } }
            'delegated|low|own' { @{ permissionType = 'delegated'; permissionClassification = 'low'; clientApplicationTenantIds = @("$($Current.tenantId)") } }
            default {
                $Type, $AppId = "$Key" -split '\|'
                @{ permissionClassification = 'all'; permissionType = $Type; clientApplicationIds = @($AppId) }
            }
        }
        try {
            $null = New-GraphPostRequest -tenantid $TenantFilter -uri "$PolicyUri/cipp-consent-policy/includes" -type POST -body (ConvertTo-Json -Compress -InputObject $Body) -ContentType 'application/json'
        } catch {
            # An include that already exists fails the POST harmlessly.
            Write-Information "Baselines: consent include $Key on $TenantFilter continued past: $($_.Exception.Message)"
        }
    }

    foreach ($Permission in @($Current.missingClassifications)) {
        if (-not $Permission) { continue }
        $null = New-GraphPostRequest -tenantid $TenantFilter -uri "https://graph.microsoft.com/beta/servicePrincipals(appId='00000003-0000-0000-c000-000000000000')/delegatedPermissionClassifications" -type POST -body (ConvertTo-Json -Compress -InputObject @{ permissionName = "$Permission"; classification = 'low' }) -ContentType 'application/json'
    }

    if ($Current.consentPolicyAssigned -ne $true) {
        $Policies = @(@($Current.otherAssignedPolicies).Where({ $_ })) + 'ManagePermissionGrantsForSelf.cipp-consent-policy'
        $null = New-GraphPostRequest -tenantid $TenantFilter -uri 'https://graph.microsoft.com/beta/policies/authorizationPolicy/authorizationPolicy' -type PATCH -body (ConvertTo-Json -Compress -InputObject @{ permissionGrantPolicyIdsAssignedToDefaultUserRole = $Policies }) -ContentType 'application/json'
    }
    Write-LogMessage -API 'Baselines' -tenant $TenantFilter -message 'Routed user app consent through the CIPP consent policy.' -Sev 'Info'
}
