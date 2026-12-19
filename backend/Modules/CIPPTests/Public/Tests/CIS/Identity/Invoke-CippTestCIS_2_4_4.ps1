function Invoke-CippTestCIS_2_4_4 {
    <#
    .SYNOPSIS
    Tests CIS M365 7.0.0 (2.4.4) - Zero-hour auto purge for Microsoft Teams SHALL be on
    #>
    param($Tenant)

    $Meta = @{ TenantFilter = $Tenant; TestId = 'CIS_2_4_4'; TestType = 'Identity'; Risk = 'Medium'; Name = 'Zero-hour auto purge for Microsoft Teams is on'; UserImpact = 'Low'; ImplementationEffort = 'Low'; Category = 'Email Protection' }

    try {
        # Test-CIPPStandardLicense answers false when the lookup fails, so a failed lookup is surfaced here first
        $null = Get-CIPPTenantCapabilities -TenantFilter $Tenant -ErrorAction Stop
        if (-not (Test-CIPPStandardLicense -StandardName 'CIS_2_4_4' -TenantFilter $Tenant -Preset DefenderForOffice365 -SkipLog)) {
            Add-CippTestResult @Meta -Status 'Unlicensed' -ResultMarkdown 'This tenant is not licensed for Microsoft Defender for Office 365 (ATP). Required capabilities: ATP_ENTERPRISE, ATP_ENTERPRISE_GOV, THREAT_INTELLIGENCE, THREAT_INTELLIGENCE_GOV.'
            return
        }

        $Policies = @(Get-CIPPTestData -TenantFilter $Tenant -Type 'ExoTeamsProtectionPolicy').Where({ $_ })
        if (-not $Policies) {
            Add-CippTestResult @Meta -Status 'Skipped' -ResultMarkdown 'ExoTeamsProtectionPolicy cache not found. Please refresh the cache for this tenant.'
            return
        }

        # A tenant normally has no Teams protection policy rule, so an empty read only counts once the collection is recorded
        $Rules = @(Get-CIPPTestData -TenantFilter $Tenant -Type 'ExoTeamsProtectionPolicyRule').Where({ $_ })
        if (-not $Rules) {
            $RuleCount = Get-CIPPDbItem -TenantFilter $Tenant -Type 'ExoTeamsProtectionPolicyRule' -CountsOnly
            if ($RuleCount.DataCount -ne 0) {
                Add-CippTestResult @Meta -Status 'Skipped' -ResultMarkdown 'ExoTeamsProtectionPolicyRule cache not found. Please refresh the cache for this tenant.'
                return
            }
        }

        $ZapOff = $Policies.Where({ $_.ZapEnabled -ne $true })
        $Excluding = $Rules.Where({ @($_.ExceptIfSentTo) + @($_.ExceptIfSentToMemberOf) + @($_.ExceptIfRecipientDomainIs) | Where-Object { $_ } })

        if (-not $ZapOff -and -not $Excluding) {
            $Status = 'Passed'
            $Result = 'Zero-hour auto purge for Teams is on and no Teams protection policy rule excludes recipients.'
        } else {
            $Status = 'Failed'
            $Problems = @(
                $ZapOff | ForEach-Object { "- ZapEnabled is off on '$($_.Name)'" }
                $Excluding | ForEach-Object { "- Rule '$($_.Name)' excludes recipients (ExceptIfSentTo, ExceptIfSentToMemberOf or ExceptIfRecipientDomainIs)" }
            )
            $Result = "Zero-hour auto purge for Teams does not cover everyone:`n`n" + ($Problems -join "`n")
        }

        Add-CippTestResult @Meta -Status $Status -ResultMarkdown $Result
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        Add-CippTestResult @Meta -Status 'Failed' -ResultMarkdown "Test failed: $($ErrorMessage.NormalizedError)"
    }
}
