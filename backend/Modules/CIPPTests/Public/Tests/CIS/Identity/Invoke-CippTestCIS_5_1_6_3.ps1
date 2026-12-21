function Invoke-CippTestCIS_5_1_6_3 {
    <#
    .SYNOPSIS
    Tests CIS M365 7.0.0 (5.1.6.3) - Ensure guest user invitations are limited
    #>
    param($Tenant)

    try {
        $Auth = Get-CIPPTestData -TenantFilter $Tenant -Type 'AuthorizationPolicy'

        if (-not $Auth) {
            Add-CippTestResult -TenantFilter $Tenant -TestId 'CIS_5_1_6_3' -TestType 'Identity' -Status 'Skipped' -ResultMarkdown 'AuthorizationPolicy cache not found. Please refresh the cache for this tenant.' -Risk 'Medium' -Name 'Guest user invitations are limited' -UserImpact 'Medium' -ImplementationEffort 'Low' -Category 'External Collaboration'
            return
        }

        $Cfg = @($Auth)[0]
        $Allow = $Cfg.allowInvitesFrom

        if ($Allow -in 'adminsAndGuestInviters', 'none') {
            $Status = 'Passed'
            $Result = "Guest invitations are limited (allowInvitesFrom: $Allow)."
        } else {
            $Status = 'Failed'
            $Result = "Guest invitations are not limited (allowInvitesFrom: $Allow). Set to 'adminsAndGuestInviters' or 'none'."
        }

        Add-CippTestResult -TenantFilter $Tenant -TestId 'CIS_5_1_6_3' -TestType 'Identity' -Status $Status -ResultMarkdown $Result -Risk 'Medium' -Name 'Guest user invitations are limited' -UserImpact 'Medium' -ImplementationEffort 'Low' -Category 'External Collaboration'
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        Add-CippTestResult -TenantFilter $Tenant -TestId 'CIS_5_1_6_3' -TestType 'Identity' -Status 'Failed' -ResultMarkdown "Test failed: $($ErrorMessage.NormalizedError)" -Risk 'Medium' -Name 'Guest user invitations are limited' -UserImpact 'Medium' -ImplementationEffort 'Low' -Category 'External Collaboration'
    }
}
