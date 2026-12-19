function Invoke-CippTestCIS_3_2_3 {
    <#
    .SYNOPSIS
    Tests CIS M365 7.0.0 (3.2.3) - Ensure DLP policies are published for Copilot users
    #>
    param($Tenant)

    try {
        $Dlp = Get-CIPPTestData -TenantFilter $Tenant -Type 'DlpCompliancePolicies'

        if (-not $Dlp) {
            Add-CippTestResult -TenantFilter $Tenant -TestId 'CIS_3_2_3' -TestType 'Identity' -Status 'Skipped' -ResultMarkdown 'DlpCompliancePolicies cache not found. Please refresh the cache for this tenant.' -Risk 'Medium' -Name 'DLP policies are published for Copilot users' -UserImpact 'Medium' -ImplementationEffort 'High' -Category 'Data Protection'
            return
        }

        # CIS: Mode is Enable and LocationInclusions includes All. Exclusions are a judgement call, so they are listed and not graded.
        $Copilot = $Dlp.Where({ $_.EnforcementPlanes -match 'CopilotExperiences' })
        $CopilotDlp = $Copilot.Where({ $_.Mode -eq 'Enable' -and $_.Enabled -eq $true -and @($_.LocationInclusions) -contains 'All' })

        if ($CopilotDlp.Count -gt 0) {
            $Status = 'Passed'
            $Result = "$($CopilotDlp.Count) enforced DLP policy/policies cover Microsoft 365 Copilot for all accounts:`n`n"
            $Result += ($CopilotDlp | ForEach-Object {
                    $Exclusions = @($_.LocationExclusions).Where({ $_ }).ForEach({ $_.DisplayName ?? $_.Name ?? $_ })
                    "- $($_.Name)$(if ($Exclusions) { " (review the exclusions: $($Exclusions -join ', '))" })"
                }) -join "`n"
        } elseif ($Copilot.Count -gt 0) {
            $Status = 'Failed'
            $Result = "No enforced DLP policy covers Microsoft 365 Copilot for all accounts. These policies include Copilot but are not in Enforce mode or are scoped to selected accounts:`n`n"
            $Result += ($Copilot | ForEach-Object { "- $($_.Name) (mode $($_.Mode))" }) -join "`n"
        } else {
            $Status = 'Failed'
            $Result = 'No DLP policy covers Microsoft 365 Copilot. Add the Microsoft 365 Copilot and Copilot Chat location, for all accounts, to at least one enforced DLP policy.'
        }

        Add-CippTestResult -TenantFilter $Tenant -TestId 'CIS_3_2_3' -TestType 'Identity' -Status $Status -ResultMarkdown $Result -Risk 'Medium' -Name 'DLP policies are published for Copilot users' -UserImpact 'Medium' -ImplementationEffort 'High' -Category 'Data Protection'
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        Add-CippTestResult -TenantFilter $Tenant -TestId 'CIS_3_2_3' -TestType 'Identity' -Status 'Failed' -ResultMarkdown "Test failed: $($ErrorMessage.NormalizedError)" -Risk 'Medium' -Name 'DLP policies are published for Copilot users' -UserImpact 'Medium' -ImplementationEffort 'High' -Category 'Data Protection'
    }
}
