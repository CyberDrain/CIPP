function Invoke-CippTestCIS_5_2_4_1 {
    <#
    .SYNOPSIS
    Tests CIS M365 7.0.0 (5.2.4.1) - 'Self service password reset enabled' SHALL be set to 'All'
    .DESCRIPTION
    The SSPR scope is not exposed through Graph, so this reads isSsprEnabled from the user registration details report:
    with the scope set to All, every member user is enabled. Administrators follow the separate admin SSPR policy and are left out.
    #>
    param($Tenant)
    $Common = @{ TenantFilter = $Tenant; TestId = 'CIS_5_2_4_1'; TestType = 'Identity'; Name = "'Self service password reset enabled' is set to 'All'"; Risk = 'Medium'; UserImpact = 'Low'; ImplementationEffort = 'Low'; Category = 'Authentication' }
    try {
        if (-not (Test-CIPPStandardLicense -StandardName 'CIS_5_2_4_1' -TenantFilter $Tenant -Preset Entra -SkipLog)) {
            Add-CippTestResult @Common -Status 'Unlicensed' -ResultMarkdown 'This tenant is not licensed for Microsoft Entra ID P1, which the user registration details report requires. Required capabilities: AAD_PREMIUM, AAD_PREMIUM_P2.'
            return
        }
        $Registrations = Get-CIPPTestData -TenantFilter $Tenant -Type 'UserRegistrationDetails'
        if (-not $Registrations) {
            Add-CippTestResult @Common -Status 'Skipped' -ResultMarkdown 'User registration details not found in the cache. Refresh the cache for this tenant.'
            return
        }

        $Members = 0
        $NotEnabled = [System.Collections.Generic.List[string]]::new()
        foreach ($Registration in $Registrations) {
            if ($Registration.userType -eq 'guest' -or $Registration.isAdmin -eq $true) { continue }
            $Members++
            if ($Registration.isSsprEnabled -ne $true) { $NotEnabled.Add([string]$Registration.userPrincipalName) }
        }

        if ($Members -eq 0) {
            $Status = 'Skipped'
            $Result = 'No non-admin member users were found in the user registration details report.'
        } elseif ($NotEnabled.Count -eq 0) {
            $Status = 'Passed'
            $Result = "Self-service password reset is enabled for all $Members non-admin member users."
        } else {
            $Status = 'Failed'
            $Shown = $NotEnabled.GetRange(0, [Math]::Min(25, $NotEnabled.Count)) -join "`n- "
            $More = if ($NotEnabled.Count -gt 25) { "`n- ...and $($NotEnabled.Count - 25) more" } else { '' }
            $Result = "Self-service password reset is not enabled for $($NotEnabled.Count) of $Members non-admin member users. In Entra ID > Password reset > Properties, set 'Self service password reset enabled' to All.`n`n- $Shown$More"
        }
        Add-CippTestResult @Common -Status $Status -ResultMarkdown $Result
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        Add-CippTestResult @Common -Status 'Failed' -ResultMarkdown "Test failed: $($ErrorMessage.NormalizedError)"
    }
}
