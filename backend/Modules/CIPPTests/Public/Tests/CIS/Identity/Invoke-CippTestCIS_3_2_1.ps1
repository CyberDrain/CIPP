function Invoke-CippTestCIS_3_2_1 {
    <#
    .SYNOPSIS
    Tests CIS M365 7.0.0 (3.2.1) - DLP policies SHALL be enabled
    #>
    param($Tenant)

    try {
        $Dlp = Get-CIPPTestData -TenantFilter $Tenant -Type 'DlpCompliancePolicies'

        if (-not $Dlp) {
            Add-CippTestResult -TenantFilter $Tenant -TestId 'CIS_3_2_1' -TestType 'Identity' -Status 'Skipped' -ResultMarkdown 'DlpCompliancePolicies cache not found. Please refresh the cache for this tenant.' -Risk 'Medium' -Name 'DLP policies are enabled' -UserImpact 'Medium' -ImplementationEffort 'High' -Category 'Data Protection'
            return
        }

        # CIS audits the mode and that one of these four locations is defined; a Copilot-only or device-only policy does not count
        $Locations = [ordered]@{ ExchangeLocation = 'Exchange'; SharePointLocation = 'SharePoint'; OneDriveLocation = 'OneDrive'; TeamsLocation = 'Teams' }
        $Enabled = $Dlp.Where({ $_.Mode -eq 'Enable' -and $_.Enabled -eq $true })
        $Covered = foreach ($Policy in $Enabled) {
            $Defined = $Locations.Keys.Where({ @($Policy.$_).Where({ $_ }).Count -gt 0 })
            if ($Defined) { "- $($Policy.Name) ($($Defined.ForEach({ $Locations[$_] }) -join ', '))" }
        }

        if ($Covered) {
            $Status = 'Passed'
            $Result = "$(@($Covered).Count) of $($Dlp.Count) DLP policy/policies are enabled in Enforce mode with an Exchange, SharePoint, OneDrive or Teams location:`n`n"
            $Result += $Covered -join "`n"
        } elseif ($Enabled.Count -gt 0) {
            $Status = 'Failed'
            $Result = "$($Enabled.Count) DLP policy/policies are enabled in Enforce mode, but none has an Exchange, SharePoint, OneDrive or Teams location:`n`n"
            $Result += ($Enabled | ForEach-Object { "- $($_.Name)" }) -join "`n"
        } else {
            $Status = 'Failed'
            $Result = "No DLP policies are enabled in Enforce mode. $(($Dlp | Measure-Object).Count) policy/policies exist but are in test/disabled state."
        }

        Add-CippTestResult -TenantFilter $Tenant -TestId 'CIS_3_2_1' -TestType 'Identity' -Status $Status -ResultMarkdown $Result -Risk 'Medium' -Name 'DLP policies are enabled' -UserImpact 'Medium' -ImplementationEffort 'High' -Category 'Data Protection'
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        Add-CippTestResult -TenantFilter $Tenant -TestId 'CIS_3_2_1' -TestType 'Identity' -Status 'Failed' -ResultMarkdown "Test failed: $($ErrorMessage.NormalizedError)" -Risk 'Medium' -Name 'DLP policies are enabled' -UserImpact 'Medium' -ImplementationEffort 'High' -Category 'Data Protection'
    }
}
