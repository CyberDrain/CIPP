function Invoke-CippTestE8_Admin_13 {
    <#
    .SYNOPSIS
    ACSC Essential Eight (Restrict Admin Privileges, ML2) - High-privilege OAuth grants are reviewed
    .DESCRIPTION
    Lists third-party and tenant-owned applications holding High or Critical permissions (Config/RiskyPermissions.json)
    through application permissions or delegated grants; Microsoft first-party apps are left out. Whether they were reviewed cannot be read, so
    any such application is reported for review.
    #>
    param($Tenant)
    $Common = @{ TenantFilter = $Tenant; TestId = 'E8_Admin_13'; TestType = 'Identity'; Name = 'High-privilege OAuth grants are reviewed'; Risk = 'Medium'; UserImpact = 'Low'; ImplementationEffort = 'Medium'; Category = 'E8 ML2 - Restrict Admin Privileges' }
    try {
        $ServicePrincipals = Get-CIPPTestData -TenantFilter $Tenant -Type 'ServicePrincipals'
        if (-not $ServicePrincipals) {
            Add-CippTestResult @Common -Status 'Skipped' -ResultMarkdown 'Service principals not found in the cache. Refresh the cache for this tenant.'
            return
        }
        $AppRoleAssignments = Get-CIPPTestData -TenantFilter $Tenant -Type 'AppRoleAssignments'
        $Grants = Get-CIPPTestData -TenantFilter $Tenant -Type 'OAuth2PermissionGrants'

        $Apps = foreach ($App in @(Get-CippTestPrivilegedApp -ServicePrincipals $ServicePrincipals -AppRoleAssignments $AppRoleAssignments -Grants $Grants)) {
            if ($App.Sp.appOwnerOrganizationId -notin 'f8cdef31-a31e-4b4a-93e4-5f571e91255a', '72f988bf-86f1-41af-91ab-2d7cd011db47') { $App }
        }

        if (-not $Apps) {
            Add-CippTestResult @Common -Status 'Passed' -ResultMarkdown 'No third-party or tenant-owned application holds a high-privilege Microsoft Graph, Exchange Online or SharePoint Online permission.'
            return
        }

        $Apps = @($Apps)
        $Result = [System.Text.StringBuilder]::new("$($Apps.Count) application(s) hold high-privilege permissions. Confirm each is still needed and that its permissions were reviewed, then remove what is not.`n`n| Name | Risk | Application permissions | Delegated permissions | Publisher |`n| :--- | :--- | :--- | :--- | :--- |`n")
        $Shown = 0
        foreach ($Risk in 'Critical', 'High') {
            foreach ($App in $Apps) {
                if ($App.Risk -ne $Risk -or $Shown -ge 50) { continue }
                $Shown++
                $Link = "https://entra.microsoft.com/#view/Microsoft_AAD_IAM/ManagedAppMenuBlade/~/Overview/objectId/$($App.Id)/appId/$($App.Sp.appId)"
                [void]$Result.Append("| [$(ConvertTo-CippMarkdownCell $App.Sp.displayName)]($Link) | $($App.Risk) | $(@($App.Application) -join ', ') | $(@($App.Delegated) -join ', ') | $(ConvertTo-CippMarkdownCell $App.Sp.publisherName) |`n")
            }
        }
        if ($Apps.Count -gt $Shown) { [void]$Result.Append("`n... and $($Apps.Count - $Shown) more application(s)`n") }
        Add-CippTestResult @Common -Status 'Investigate' -ResultMarkdown $Result.ToString()
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        Add-CippTestResult @Common -Status 'Failed' -ResultMarkdown "Test failed: $($ErrorMessage.NormalizedError)"
    }
}
