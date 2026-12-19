function Invoke-CippTestCIS_7_2_8 {
    <#
    .SYNOPSIS
    Tests CIS M365 7.0.0 (7.2.8) - External sharing SHALL be restricted by security group
    #>
    param($Tenant)

    try {
        $SPO = Get-CIPPTestData -TenantFilter $Tenant -Type 'SPOTenant'

        if (-not $SPO) {
            Add-CippTestResult -TenantFilter $Tenant -TestId 'CIS_7_2_8' -TestType 'Identity' -Status 'Skipped' -ResultMarkdown 'SPOTenant cache not found. Please refresh the cache for this tenant.' -Risk 'Medium' -Name 'External sharing is restricted by security group' -UserImpact 'Medium' -ImplementationEffort 'Low' -Category 'External Collaboration'
            return
        }

        $Cfg = @($SPO)[0]
        # CSOM names for Get-SPOTenant's WhoCanShareAuthenticatedGuestAllowList and WhoCanShareAnonymousAllowList.
        # Its GUIDs can arrive wrapped as "/Guid(...)/".
        $GuidPattern = '[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}'
        $Authenticated = @(foreach ($Id in @($Cfg.GuestSharingGroupAllowListInTenantByGroupId)) { if ("$Id" -match $GuidPattern) { $Matches[0] } })
        $Anyone = @(foreach ($Id in @($Cfg.WhoCanShareAllowListInTenantByGroupId)) { if ("$Id" -match $GuidPattern) { $Matches[0] } })

        if ("$($Cfg.SharingCapability)" -in '0', 'Disabled') {
            $Status = 'Passed'
            $Result = 'External sharing is disabled for SharePoint and OneDrive, so no security group restriction is needed.'
        } elseif ($Authenticated.Count + $Anyone.Count -eq 0) {
            $Status = 'Failed'
            $Result = 'Any user can share externally. Allow only users in specific security groups to share externally (SharePoint admin center > Policies > Sharing > More external sharing settings).'
        } else {
            $Names = @{}
            foreach ($Group in @(Get-CIPPTestData -TenantFilter $Tenant -Type 'Groups' -Fields 'id', 'displayName' -Id @($Authenticated + $Anyone))) {
                if ($Group.id) { $Names[$Group.id] = $Group.displayName }
            }
            $Rows = @(
                foreach ($Id in $Authenticated) { "| $(ConvertTo-CippMarkdownCell ($Names[$Id] ?? $Id)) | Authenticated guests only |" }
                foreach ($Id in $Anyone) { "| $(ConvertTo-CippMarkdownCell ($Names[$Id] ?? $Id)) | Anyone links and authenticated guests |" }
            )
            $Status = 'Passed'
            $Result = "External sharing is limited to the members of these security groups:`n`n| Group | May share with |`n| :--- | :--- |`n$($Rows -join "`n")"
        }

        Add-CippTestResult -TenantFilter $Tenant -TestId 'CIS_7_2_8' -TestType 'Identity' -Status $Status -ResultMarkdown $Result -Risk 'Medium' -Name 'External sharing is restricted by security group' -UserImpact 'Medium' -ImplementationEffort 'Low' -Category 'External Collaboration'
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        Add-CippTestResult -TenantFilter $Tenant -TestId 'CIS_7_2_8' -TestType 'Identity' -Status 'Failed' -ResultMarkdown "Test failed: $($ErrorMessage.NormalizedError)" -Risk 'Medium' -Name 'External sharing is restricted by security group' -UserImpact 'Medium' -ImplementationEffort 'Low' -Category 'External Collaboration'
    }
}
