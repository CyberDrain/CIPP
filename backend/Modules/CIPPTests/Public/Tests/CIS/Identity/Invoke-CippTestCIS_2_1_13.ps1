function Invoke-CippTestCIS_2_1_13 {
    <#
    .SYNOPSIS
    Tests CIS M365 7.0.0 (2.1.13) - Connection filter safe list SHALL be off
    #>
    param($Tenant)

    $Meta = @{ TenantFilter = $Tenant; TestId = 'CIS_2_1_13'; TestType = 'Identity'; Risk = 'Medium'; Name = 'Connection filter safe list is off'; UserImpact = 'Low'; ImplementationEffort = 'Low'; Category = 'Email Protection' }

    try {
        $Policies = Get-CIPPTestData -TenantFilter $Tenant -Type 'ExoHostedConnectionFilterPolicy'
        $Default = @($Policies).Where({ $_.IsDefault -eq $true }, 'First')[0]
        if ($null -eq $Default.EnableSafeList) {
            Add-CippTestResult @Meta -Status 'Skipped' -ResultMarkdown 'No default connection filter policy with an EnableSafeList value in the ExoHostedConnectionFilterPolicy cache. Please refresh the cache for this tenant.'
            return
        }

        if ($Default.EnableSafeList -eq $false) {
            $Status = 'Passed'
            $Result = "The safe list is off on connection filter policy '$($Default.Identity)'."
        } else {
            $Status = 'Failed'
            $Result = "The safe list is on (EnableSafeList) on connection filter policy '$($Default.Identity)'."
        }

        Add-CippTestResult @Meta -Status $Status -ResultMarkdown $Result
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        Add-CippTestResult @Meta -Status 'Failed' -ResultMarkdown "Test failed: $($ErrorMessage.NormalizedError)"
    }
}
