function Invoke-CippTestCIS_6_3_1 {
    <#
    .SYNOPSIS
    Tests CIS M365 7.0.0 (6.3.1) - Users installing Outlook add-ins SHALL NOT be allowed
    #>
    param($Tenant)

    $Meta = @{ TenantFilter = $Tenant; TestId = 'CIS_6_3_1'; TestType = 'Identity'; Risk = 'Medium'; Name = 'Users installing Outlook add-ins is not allowed'; UserImpact = 'Low'; ImplementationEffort = 'Low'; Category = 'Email Protection' }

    try {
        $Policies = @(Get-CIPPTestData -TenantFilter $Tenant -Type 'ExoRoleAssignmentPolicy').Where({ $_ })
        $Default = $Policies.Where({ $_.IsDefault -eq $true }, 'First')[0]

        if (-not $Default) {
            Add-CippTestResult @Meta -Status 'Skipped' -ResultMarkdown 'No default role assignment policy found in the ExoRoleAssignmentPolicy cache. Please refresh the cache for this tenant.'
            return
        }

        $Assigned = @($Default.AssignedRoles)
        $AddInRoles = @('My Custom Apps', 'My Marketplace Apps', 'My ReadWriteMailbox Apps').Where({ $_ -in $Assigned })

        if (-not $AddInRoles) {
            $Status = 'Passed'
            $Result = "The default role assignment policy '$($Default.Name)' does not let users install Outlook add-ins."
        } else {
            $Status = 'Failed'
            $Result = "The default role assignment policy '$($Default.Name)' still assigns: $($AddInRoles -join ', ')."
        }

        Add-CippTestResult @Meta -Status $Status -ResultMarkdown $Result
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        Add-CippTestResult @Meta -Status 'Failed' -ResultMarkdown "Test failed: $($ErrorMessage.NormalizedError)"
    }
}
