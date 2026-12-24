function Invoke-CippTestSMB1001_1_9 {
    <#
    .SYNOPSIS
    Tests SMB1001 (1.9) - Implement application control

    .DESCRIPTION
    SMB1001 1.9 (Level 5) requires software allowlisting on workstations via App Control for
    Business / WDAC / AppLocker. Verifies an Intune Settings Catalog policy configuring one of
    them is assigned; whether it enforces or audits is not checked.
    #>
    param($Tenant)
    $Common = @{ TenantFilter = $Tenant; TestId = 'SMB1001_1_9'; TestType = 'Devices'; Name = 'Application control limits unauthorised software'; Risk = 'High'; UserImpact = 'Medium'; ImplementationEffort = 'High'; Category = 'Device' }
    try {
        $ConfigPolicies = Get-CIPPTestData -TenantFilter $Tenant -Type 'IntuneConfigurationPolicies'
        if (-not $ConfigPolicies) {
            Add-CippTestResult @Common -Status 'Skipped' -ResultMarkdown 'No data found in database. This may be due to missing Intune licenses or data collection not yet completed.'
            return
        }

        $AppControlPolicies = $ConfigPolicies.Where({
                $Ids = $_.settings.settingInstance.settingDefinitionId
                ($Ids -match 'applicationcontrol') -or ($Ids -match 'smartappcontrol') -or ($Ids -match 'applocker')
            })
        $Assigned = $AppControlPolicies.Where({ $_.assignments -and $_.assignments.Count -gt 0 })

        if ($Assigned) {
            $Status = 'Passed'
            $Result = "$($Assigned.Count) application control policy/policies (App Control for Business, WDAC, Smart App Control or AppLocker) are configured and assigned. Confirm they enforce rather than audit:`n`n- $(@($Assigned.name) -join "`n- ")"
        } elseif ($AppControlPolicies) {
            $Status = 'Failed'
            $Result = "$($AppControlPolicies.Count) application control policy/policies exist but none are assigned:`n`n- $(@($AppControlPolicies.name) -join "`n- ")"
        } else {
            $Status = 'Failed'
            $Result = 'No App Control for Business, WDAC, Smart App Control or AppLocker policy is deployed via Intune. SMB1001 1.9 requires software allowlisting on workstations.'
        }
        Add-CippTestResult @Common -Status $Status -ResultMarkdown $Result
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        Add-CippTestResult @Common -Status 'Failed' -ResultMarkdown "Test failed: $($ErrorMessage.NormalizedError)"
    }
}
