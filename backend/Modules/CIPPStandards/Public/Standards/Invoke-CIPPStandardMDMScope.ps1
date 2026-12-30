function Invoke-CIPPStandardMDMScope {
    <#
    .FUNCTIONALITY
        Internal
    .COMPONENT
        (APIName) MDMScope
    .SYNOPSIS
        (Label) Configure MDM user scope
    .DESCRIPTION
        (Helptext) Configures the MDM user scope. This also sets the terms of use, discovery and compliance URL to default URLs.
        (DocsDescription) Configures the MDM user scope. This also sets the terms of use URL, discovery URL and compliance URL to default values.
    .NOTES
        CAT
            Intune Standards
        TAG
        EXECUTIVETEXT
            Defines which users can enroll their devices in mobile device management, controlling access to corporate resources and applications. This setting determines the scope of device management coverage and ensures appropriate users have access to necessary business tools.
        ADDEDCOMPONENT
            {"name":"appliesTo","label":"MDM User Scope?","type":"radio","options":[{"label":"All","value":"all"},{"label":"None","value":"none"},{"label":"Custom Group","value":"selected"}]}
            {"type":"textField","name":"standards.MDMScope.customGroup","label":"Custom Group Name","required":false}
        IMPACT
            Low Impact
        ADDEDDATE
            2025-02-18
        POWERSHELLEQUIVALENT
            Graph API
        RECOMMENDEDBY
        REQUIREDCAPABILITIES
            "INTUNE_A"
            "MDM_Services"
            "EMS"
            "SCCM"
            "MICROSOFTINTUNEPLAN1"
        UPDATECOMMENTBLOCK
            Run the Tools\Update-StandardsComments.ps1 script to update this comment block
    .LINK
        https://docs.cipp.app/user-documentation/tenant/standards/alignment/templates/available-standards
    #>

    param($Tenant, $Settings)
    $TestResult = Test-CIPPStandardLicense -StandardName 'MDMScope' -TenantFilter $Tenant -Preset Intune

    if ($TestResult -eq $false) {
        return $true
    } #we're done.

    try {
        $CurrentInfo = New-GraphGetRequest -uri 'https://graph.microsoft.com/beta/policies/mobileDeviceManagementPolicies/0000000a-0000-0000-c000-000000000000?$select=termsOfUseUrl,discoveryUrl,complianceUrl,appliesTo&$expand=includedGroups($select=id,displayName)' -tenantid $Tenant
    } catch {
        $ErrorMessage = Get-NormalizedError -Message $_.Exception.Message
        Write-LogMessage -API 'Standards' -Tenant $Tenant -Message "Could not get the MDM Scope state for $Tenant. Error: $ErrorMessage" -Sev Error
        return
    }

    $DefaultUrls = @{
        termsOfUseUrl = 'https://portal.manage.microsoft.com/TermsofUse.aspx'
        discoveryUrl  = 'https://enrollment.manage.microsoft.com/enrollmentserver/discovery.svc'
        complianceUrl = 'https://portal.manage.microsoft.com/?portalAction=Compliance'
    }
    # Other groups may be included as well, so only the wanted group decides.
    $GroupIncluded = [bool]$Settings.customGroup -and $CurrentInfo.includedGroups.displayName -contains $Settings.customGroup

    $StateIsCorrect = ($CurrentInfo.termsOfUseUrl -eq $DefaultUrls.termsOfUseUrl) -and
    ($CurrentInfo.discoveryUrl -eq $DefaultUrls.discoveryUrl) -and
    ($CurrentInfo.complianceUrl -eq $DefaultUrls.complianceUrl) -and
    ($CurrentInfo.appliesTo -eq $Settings.appliesTo) -and
    ($Settings.appliesTo -ne 'selected' -or $GroupIncluded)

    $CompareField = [PSCustomObject]@{
        termsOfUseUrl = $CurrentInfo.termsOfUseUrl
        discoveryUrl  = $CurrentInfo.discoveryUrl
        complianceUrl = $CurrentInfo.complianceUrl
        appliesTo     = $CurrentInfo.appliesTo
        customGroup   = $CurrentInfo.includedGroups.displayName
    }

    if ($Settings.remediate -eq $true) {
        if ($StateIsCorrect -eq $true) {
            Write-LogMessage -API 'Standards' -tenant $tenant -message 'MDM Scope already correctly configured' -sev Info
        } else {
            $GraphParam = @{
                tenantid     = $tenant
                Uri          = 'https://graph.microsoft.com/beta/policies/mobileDeviceManagementPolicies/0000000a-0000-0000-c000-000000000000'
                ContentType  = 'application/json; charset=utf-8'
                asApp        = $false
                type         = 'PATCH'
                AddedHeaders = @{'Accept-Language' = 0 }
                Body         = $DefaultUrls | ConvertTo-Json
            }

            try {
                New-GraphPostRequest @GraphParam
                Write-LogMessage -API 'Standards' -tenant $tenant -message 'Successfully configured MDM Scope' -sev Info
            } catch {
                $ErrorMessage = Get-NormalizedError -Message $_.Exception.Message
                Write-LogMessage -API 'Standards' -tenant $tenant -message 'Failed to configure MDM Scope.' -sev Error -LogData $ErrorMessage
            }

            # Workaround for MDM Scope Assignment error: "Could not set MDM Scope for [TENANT]: Simultaneous patch requests on both the appliesTo and URL properties are currently not supported."
            if ($Settings.appliesTo -ne 'selected') {
                $GraphParam = @{
                    tenantid     = $tenant
                    Uri          = 'https://graph.microsoft.com/beta/policies/mobileDeviceManagementPolicies/0000000a-0000-0000-c000-000000000000'
                    ContentType  = 'application/json; charset=utf-8'
                    asApp        = $false
                    type         = 'PATCH'
                    AddedHeaders = @{'Accept-Language' = 0 }
                    Body         = @{
                        'appliesTo' = $Settings.appliesTo
                    } | ConvertTo-Json
                }

                try {
                    New-GraphPostRequest @GraphParam
                    Write-LogMessage -API 'Standards' -tenant $tenant -message "Successfully assigned $($Settings.appliesTo) to MDM Scope" -sev Info
                } catch {
                    $ErrorMessage = Get-NormalizedError -Message $_.Exception.Message
                    Write-LogMessage -API 'Standards' -tenant $tenant -message "Failed to assign $($Settings.appliesTo) to MDM Scope." -sev Error -LogData $ErrorMessage
                }
            } else {
                try {
                    $SafeGroupName = [uri]::EscapeDataString((ConvertTo-CIPPODataFilterValue -Value $Settings.customGroup))
                    $GroupID = (New-GraphGetRequest -Uri "https://graph.microsoft.com/beta/groups?`$top=999&`$select=id,displayName&`$filter=displayName eq '$SafeGroupName'" -tenantid $tenant -asApp $true).id
                    if (-not $GroupID) { throw 'No group with that name was found in the tenant.' }
                    $GraphParam = @{
                        tenantid     = $tenant
                        Uri          = 'https://graph.microsoft.com/beta/policies/mobileDeviceManagementPolicies/0000000a-0000-0000-c000-000000000000/includedGroups/$ref'
                        ContentType  = 'application/json; charset=utf-8'
                        asApp        = $false
                        type         = 'POST'
                        AddedHeaders = @{'Accept-Language' = 0 }
                        Body         = @{
                            '@odata.id' = "https://graph.microsoft.com/odata/groups('$GroupID')"
                        } | ConvertTo-Json
                    }
                    New-GraphPostRequest @GraphParam
                    Write-LogMessage -API 'Standards' -tenant $tenant -message "Successfully assigned $($Settings.customGroup) to MDM Scope" -sev Info
                } catch {
                    $ErrorMessage = Get-NormalizedError -Message $_.Exception.Message
                    Write-LogMessage -API 'Standards' -tenant $tenant -message "Failed to assign $($Settings.customGroup) to MDM Scope. Error: $ErrorMessage" -sev Error -LogData $ErrorMessage
                }
            }
        }
    }

    if ($Settings.alert -eq $true) {
        if ($StateIsCorrect -eq $true) {
            Write-LogMessage -API 'Standards' -tenant $tenant -message 'MDM Scope is correctly configured' -sev Info
        } else {
            Write-StandardsAlert -message 'MDM Scope is not correctly configured' -object $CompareField -tenant $tenant -standardName 'MDMScope' -standardId $Settings.standardId
            Write-LogMessage -API 'Standards' -tenant $tenant -message 'MDM Scope is not correctly configured' -sev Info
        }
    }

    if ($Settings.report -eq $true) {
        $CurrentValue = @{
            termsOfUseUrl = $CurrentInfo.termsOfUseUrl
            discoveryUrl  = $CurrentInfo.discoveryUrl
            complianceUrl = $CurrentInfo.complianceUrl
            appliesTo     = $CurrentInfo.appliesTo
        }
        $ExpectedValue = $DefaultUrls + @{ appliesTo = $Settings.appliesTo }
        if ($Settings.appliesTo -eq 'selected') {
            $CurrentValue.customGroupIncluded = $GroupIncluded
            $ExpectedValue.customGroupIncluded = $true
        }
        Set-CIPPStandardsCompareField -FieldName 'standards.MDMScope' -CurrentValue $CurrentValue -ExpectedValue $ExpectedValue -TenantFilter $Tenant
    }

}
