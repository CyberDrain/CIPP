function Invoke-CippTestCIS_5_1_2_4 {
    <#
    .SYNOPSIS
    Tests CIS M365 7.0.0 (5.1.2.4) - Access to the Entra admin center SHALL be restricted
    #>
    param($Tenant)
    $Common = @{ TenantFilter = $Tenant; TestId = 'CIS_5_1_2_4'; TestType = 'Identity'; Name = 'Access to the Entra admin center is restricted'; Risk = 'Medium'; UserImpact = 'Low'; ImplementationEffort = 'Low'; Category = 'Identity' }
    try {
        $Setting = @(Get-CIPPTestData -TenantFilter $Tenant -Type 'EntraUxSettings')[0]
        if (-not $Setting) {
            Add-CippTestResult @Common -Status 'Skipped' -ResultMarkdown 'Entra admin center settings not found in the cache. Refresh the cache for this tenant.'
            return
        }
        if ([string]$Setting.restrictNonAdminAccess -eq 'true') {
            Add-CippTestResult @Common -Status 'Passed' -ResultMarkdown 'Non-administrators cannot open the Microsoft Entra admin center.'
        } else {
            Add-CippTestResult @Common -Status 'Failed' -ResultMarkdown "Non-administrators can open the Microsoft Entra admin center. In Entra ID > User settings, set 'Restrict access to Microsoft Entra admin center' to Yes."
        }
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        Add-CippTestResult @Common -Status 'Failed' -ResultMarkdown "Test failed: $($ErrorMessage.NormalizedError)"
    }
}
