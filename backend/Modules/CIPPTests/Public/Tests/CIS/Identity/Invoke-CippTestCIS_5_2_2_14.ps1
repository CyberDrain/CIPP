function Invoke-CippTestCIS_5_2_2_14 {
    <#
    .SYNOPSIS
    Tests CIS M365 7.0.0 (5.2.2.14) - Ensure trusted 'named locations' are defined
    #>
    param($Tenant)

    try {
        $Locations = Get-CIPPTestData -TenantFilter $Tenant -Type 'NamedLocations'

        # The collector records a count row even for zero named locations; no row means it has not run
        if (-not $Locations -and -not (Get-CIPPDbItem -TenantFilter $Tenant -Type 'NamedLocations' -CountsOnly)) {
            Add-CippTestResult -TenantFilter $Tenant -TestId 'CIS_5_2_2_14' -TestType 'Identity' -Status 'Skipped' -ResultMarkdown 'NamedLocations cache not found. Please refresh the cache for this tenant.' -Risk 'High' -Name 'Trusted named locations are defined' -UserImpact 'Low' -ImplementationEffort 'Low' -Category 'Authentication'
            return
        }

        $Trusted = @($Locations).Where({
            $_.'@odata.type' -eq '#microsoft.graph.ipNamedLocation' -and $_.isTrusted -eq $true -and @($_.ipRanges).Where({ $_ })
        })

        if ($Trusted) {
            $Status = 'Passed'
            $Result = "$($Trusted.Count) trusted IP range named location(s) defined:`n`n"
            $Result += ($Trusted | ForEach-Object { "- $($_.displayName)" }) -join "`n"
        } else {
            $Status = 'Failed'
            $Result = 'No IP range named location is marked as trusted with at least one IP range.'
        }

        Add-CippTestResult -TenantFilter $Tenant -TestId 'CIS_5_2_2_14' -TestType 'Identity' -Status $Status -ResultMarkdown $Result -Risk 'High' -Name 'Trusted named locations are defined' -UserImpact 'Low' -ImplementationEffort 'Low' -Category 'Authentication'
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        Add-CippTestResult -TenantFilter $Tenant -TestId 'CIS_5_2_2_14' -TestType 'Identity' -Status 'Failed' -ResultMarkdown "Test failed: $($ErrorMessage.NormalizedError)" -Risk 'High' -Name 'Trusted named locations are defined' -UserImpact 'Low' -ImplementationEffort 'Low' -Category 'Authentication'
    }
}
