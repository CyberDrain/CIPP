function Invoke-CippTestCIS_2_4_2 {
    <#
    .SYNOPSIS
    Tests CIS M365 7.0.0 (2.4.2) - Priority accounts SHALL have 'Strict protection' presets applied
    #>
    param($Tenant)

    try {
        $Preset = Get-CIPPTestData -TenantFilter $Tenant -Type 'ExoPresetSecurityPolicy' -ErrorAction Stop
        if (-not $Preset) {
            $PresetCount = Get-CIPPDbItem -TenantFilter $Tenant -Type 'ExoPresetSecurityPolicy' -CountsOnly -ErrorAction Stop
            if ($PresetCount.DataCount -ne 0) {
                $Result = if ($PresetCount) {
                    'ExoPresetSecurityPolicy cache is incomplete. Please refresh the cache for this tenant.'
                } else {
                    'ExoPresetSecurityPolicy cache not found. Please refresh the cache for this tenant.'
                }
                Add-CippTestResult -TenantFilter $Tenant -TestId 'CIS_2_4_2' -TestType 'Identity' -Status 'Skipped' -ResultMarkdown $Result -Risk 'High' -Name "Priority accounts have 'Strict protection' presets applied" -UserImpact 'Low' -ImplementationEffort 'Medium' -Category 'Email Protection'
                return
            }
        }

        # Without a cached Defender rule the tenant may be EOP-only
        if ($Preset.RuleType -notcontains 'ATP') {
            $null = Get-CIPPTenantCapabilities -TenantFilter $Tenant -ErrorAction Stop
            if (-not (Test-CIPPStandardLicense -StandardName 'CIS_2_4_2' -TenantFilter $Tenant -Preset DefenderForOffice365 -SkipLog)) {
                Add-CippTestResult -TenantFilter $Tenant -TestId 'CIS_2_4_2' -TestType 'Identity' -Status 'Unlicensed' -ResultMarkdown 'This tenant is not licensed for Microsoft Defender for Office 365 (ATP). Required capabilities: ATP_ENTERPRISE, ATP_ENTERPRISE_GOV, THREAT_INTELLIGENCE, THREAT_INTELLIGENCE_GOV.' -Risk 'High' -Name "Priority accounts have 'Strict protection' presets applied" -UserImpact 'Low' -ImplementationEffort 'Medium' -Category 'Email Protection'
                return
            }
        }

        # CIS audits both Strict preset rules: each enabled and scoped to users or groups
        $Problems = foreach ($RuleType in 'EOP', 'ATP') {
            $Rule = @($Preset).Where({ $_.Identity -like '*Strict Preset Security Policy*' -and $_.RuleType -eq $RuleType }, 'First')[0]
            if (-not $Rule) {
                "- The $RuleType Strict preset rule does not exist"
            } elseif ($Rule.State -ne 'Enabled') {
                "- The $RuleType Strict preset rule is not enabled"
            } elseif (-not (@($Rule.SentTo) + @($Rule.SentToMemberOf)).Where({ $_ })) {
                "- The $RuleType Strict preset rule has no users or groups (SentTo, SentToMemberOf)"
            }
        }

        if (-not $Problems) {
            $Status = 'Passed'
            $Result = 'The Strict preset security policy is enabled and scoped to users or groups in both its EOP and its Defender for Office 365 rule. Whether those are the priority accounts is not checked.'
        } else {
            $Status = 'Failed'
            $Result = "The Strict preset security policy is not applied to priority accounts:`n`n" + ($Problems -join "`n")
        }

        Add-CippTestResult -TenantFilter $Tenant -TestId 'CIS_2_4_2' -TestType 'Identity' -Status $Status -ResultMarkdown $Result -Risk 'High' -Name "Priority accounts have 'Strict protection' presets applied" -UserImpact 'Low' -ImplementationEffort 'Medium' -Category 'Email Protection'
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        Add-CippTestResult -TenantFilter $Tenant -TestId 'CIS_2_4_2' -TestType 'Identity' -Status 'Failed' -ResultMarkdown "Test failed: $($ErrorMessage.NormalizedError)" -Risk 'High' -Name "Priority accounts have 'Strict protection' presets applied" -UserImpact 'Low' -ImplementationEffort 'Medium' -Category 'Email Protection'
    }
}
