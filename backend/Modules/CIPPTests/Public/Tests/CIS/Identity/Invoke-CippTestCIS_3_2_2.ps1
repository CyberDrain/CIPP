function Invoke-CippTestCIS_3_2_2 {
    <#
    .SYNOPSIS
    Tests CIS M365 7.0.0 (3.2.2) - DLP policies SHALL be enabled for Microsoft Teams
    #>
    param($Tenant)

    try {
        $Dlp = Get-CIPPTestData -TenantFilter $Tenant -Type 'DlpCompliancePolicies'

        if (-not $Dlp) {
            Add-CippTestResult -TenantFilter $Tenant -TestId 'CIS_3_2_2' -TestType 'Identity' -Status 'Skipped' -ResultMarkdown 'DlpCompliancePolicies cache not found. Please refresh the cache for this tenant.' -Risk 'Medium' -Name 'DLP policies are enabled for Microsoft Teams' -UserImpact 'Medium' -ImplementationEffort 'High' -Category 'Data Protection'
            return
        }

        # CIS: Mode is Enable and TeamsLocation includes All. Exceptions are a judgement call, so they are listed and not graded.
        $Teams = $Dlp.Where({ @($_.TeamsLocation).Where({ $_ }).Count -gt 0 })
        $TeamsDlp = $Teams.Where({ $_.Mode -eq 'Enable' -and $_.Enabled -eq $true -and @($_.TeamsLocation) -contains 'All' })

        if ($TeamsDlp.Count -gt 0) {
            $Status = 'Passed'
            $Result = "$($TeamsDlp.Count) enforced DLP policy/policies cover all Microsoft Teams accounts:`n`n"
            $Result += ($TeamsDlp | ForEach-Object {
                    $Exceptions = @($_.TeamsLocationException).Where({ $_ }).ForEach({ $_.DisplayName ?? $_.Name ?? $_ })
                    "- $($_.Name)$(if ($Exceptions) { " (review the exceptions: $($Exceptions -join ', '))" })"
                }) -join "`n"
        } elseif ($Teams.Count -gt 0) {
            $Status = 'Failed'
            $Result = "No enforced DLP policy covers all Microsoft Teams accounts. These policies include Teams but are not in Enforce mode or are scoped to selected accounts:`n`n"
            $Result += ($Teams | ForEach-Object { "- $($_.Name) (mode $($_.Mode))" }) -join "`n"
        } else {
            $Status = 'Failed'
            $Result = 'No DLP policy covers Microsoft Teams. Add the Teams chat and channel messages location, for all accounts, to at least one enforced DLP policy.'
        }

        Add-CippTestResult -TenantFilter $Tenant -TestId 'CIS_3_2_2' -TestType 'Identity' -Status $Status -ResultMarkdown $Result -Risk 'Medium' -Name 'DLP policies are enabled for Microsoft Teams' -UserImpact 'Medium' -ImplementationEffort 'High' -Category 'Data Protection'
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        Add-CippTestResult -TenantFilter $Tenant -TestId 'CIS_3_2_2' -TestType 'Identity' -Status 'Failed' -ResultMarkdown "Test failed: $($ErrorMessage.NormalizedError)" -Risk 'Medium' -Name 'DLP policies are enabled for Microsoft Teams' -UserImpact 'Medium' -ImplementationEffort 'High' -Category 'Data Protection'
    }
}
