function Invoke-CippTestCIS_1_3_9 {
    <#
    .SYNOPSIS
    Tests CIS M365 7.0.0 (1.3.9) - Shared bookings pages SHALL be restricted to select users
    #>
    param($Tenant)

    try {
        $OrgConfig = Get-CIPPTestData -TenantFilter $Tenant -Type 'ExoOrganizationConfig'

        if (-not $OrgConfig) {
            Add-CippTestResult -TenantFilter $Tenant -TestId 'CIS_1_3_9' -TestType 'Identity' -Status 'Skipped' -ResultMarkdown 'ExoOrganizationConfig cache not found. Please refresh the cache for this tenant.' -Risk 'Medium' -Name 'Shared bookings pages are restricted to select users' -UserImpact 'Medium' -ImplementationEffort 'Medium' -Category 'Data Protection'
            return
        }

        $Cfg = @($OrgConfig)[0]

        if ($Cfg.BookingsEnabled -eq $false) {
            $Status = 'Passed'
            $Result = 'Bookings is disabled at the organisation level (BookingsEnabled: false) — a more restrictive and compliant configuration.'
        } else {
            $Owa = Get-CIPPTestData -TenantFilter $Tenant -Type 'OwaMailboxPolicy'

            if (-not $Owa) {
                Add-CippTestResult -TenantFilter $Tenant -TestId 'CIS_1_3_9' -TestType 'Identity' -Status 'Skipped' -ResultMarkdown 'Bookings is enabled at the organisation level and the OwaMailboxPolicy cache was not found. Please refresh the cache for this tenant.' -Risk 'Medium' -Name 'Shared bookings pages are restricted to select users' -UserImpact 'Medium' -ImplementationEffort 'Medium' -Category 'Data Protection'
                return
            }

            $Default = $Owa.Where({ $_.IsDefault -eq $true }, 'First')[0]
            if (-not $Default) { $Default = $Owa.Where({ $_.Identity -eq 'OwaMailboxPolicy-Default' }, 'First')[0] }

            if ($Default.BookingsMailboxCreationEnabled -isnot [bool]) {
                Add-CippTestResult -TenantFilter $Tenant -TestId 'CIS_1_3_9' -TestType 'Identity' -Status 'Skipped' -ResultMarkdown 'Bookings is enabled at the organisation level and the default OWA mailbox policy or its BookingsMailboxCreationEnabled setting was not found in the cache. Please refresh the cache for this tenant.' -Risk 'Medium' -Name 'Shared bookings pages are restricted to select users' -UserImpact 'Medium' -ImplementationEffort 'Medium' -Category 'Data Protection'
                return
            }

            if ($Default.BookingsMailboxCreationEnabled -eq $false) {
                $Status = 'Passed'
                $Result = "Bookings is enabled at the organisation level, but creating shared booking pages is disabled on '$($Default.Identity)' (BookingsMailboxCreationEnabled: false)."
            } else {
                $Status = 'Failed'
                $Result = "Bookings is enabled at the organisation level (BookingsEnabled: true) and creating shared booking pages is allowed on '$($Default.Identity)' (BookingsMailboxCreationEnabled: $($Default.BookingsMailboxCreationEnabled)). Either disable Bookings organisation-wide, or set BookingsMailboxCreationEnabled = `$false on the default OWA mailbox policy and assign Bookings access to specific users via a separate policy."
            }
        }

        Add-CippTestResult -TenantFilter $Tenant -TestId 'CIS_1_3_9' -TestType 'Identity' -Status $Status -ResultMarkdown $Result -Risk 'Medium' -Name 'Shared bookings pages are restricted to select users' -UserImpact 'Medium' -ImplementationEffort 'Medium' -Category 'Data Protection'
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        Add-CippTestResult -TenantFilter $Tenant -TestId 'CIS_1_3_9' -TestType 'Identity' -Status 'Failed' -ResultMarkdown "Test failed: $($ErrorMessage.NormalizedError)" -Risk 'Medium' -Name 'Shared bookings pages are restricted to select users' -UserImpact 'Medium' -ImplementationEffort 'Medium' -Category 'Data Protection'
    }
}
