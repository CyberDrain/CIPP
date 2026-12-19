function Invoke-CippTestCIS_2_1_12 {
    <#
    .SYNOPSIS
    Tests CIS M365 7.0.0 (2.1.12) - Connection filter IP allow list SHALL NOT be used
    #>
    param($Tenant)

    $Meta = @{ TenantFilter = $Tenant; TestId = 'CIS_2_1_12'; TestType = 'Identity'; Risk = 'Medium'; Name = 'Connection filter IP allow list is not used'; UserImpact = 'Low'; ImplementationEffort = 'Low'; Category = 'Email Protection' }

    try {
        $Policies = Get-CIPPTestData -TenantFilter $Tenant -Type 'ExoHostedConnectionFilterPolicy'
        $Default = @($Policies).Where({ $_.IsDefault -eq $true }, 'First')[0]
        if (-not $Default) {
            Add-CippTestResult @Meta -Status 'Skipped' -ResultMarkdown 'No default connection filter policy in the ExoHostedConnectionFilterPolicy cache. Please refresh the cache for this tenant.'
            return
        }

        $AllowList = @($Default.IPAllowList).Where({ $_ })
        if ($AllowList.Count -eq 0) {
            $Status = 'Passed'
            $Result = "The IP allow list of connection filter policy '$($Default.Identity)' is empty."
        } else {
            $Status = 'Failed'
            $Result = "The IP allow list of connection filter policy '$($Default.Identity)' holds $($AllowList.Count) entry/entries:`n`n" + (($AllowList | ForEach-Object { "- $_" }) -join "`n")
        }

        Add-CippTestResult @Meta -Status $Status -ResultMarkdown $Result
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        Add-CippTestResult @Meta -Status 'Failed' -ResultMarkdown "Test failed: $($ErrorMessage.NormalizedError)"
    }
}
