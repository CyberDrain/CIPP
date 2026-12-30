function Invoke-CippTestCIS_5_3_5 {
    <#
    .SYNOPSIS
    Tests CIS M365 7.0.0 (5.3.5) - Approval SHALL be required for Privileged Role Administrator activation
    #>
    param($Tenant)

    try {
        $Policies = Get-CIPPTestData -TenantFilter $Tenant -Type 'RoleManagementPolicies'

        if (-not $Policies) {
            Add-CippTestResult -TenantFilter $Tenant -TestId 'CIS_5_3_5' -TestType 'Identity' -Status 'Skipped' -ResultMarkdown 'RoleManagementPolicies cache not found. PIM role settings need Microsoft Entra ID P2; refresh the cache for this tenant.' -Risk 'High' -Name 'Approval is required for Privileged Role Administrator activation' -UserImpact 'Medium' -ImplementationEffort 'Medium' -Category 'Privileged Access'
            return
        }

        # PIM policy assignments carry the built-in role's template id as roleDefinitionId.
        $Policy = $Policies.Where({ $_.roleDefinitionId -eq 'e8611ab8-c189-46e8-94e1-60213ab1f814' }, 'First')[0]
        $Approval = if ($Policy) { $Policy.rules.Where({ $_.id -eq 'Approval_EndUser_Assignment' }, 'First')[0].setting }
        $Approvers = @($Approval.approvalStages.primaryApprovers).Where({ $_ })

        if (-not $Policy) {
            $Status = 'Failed'
            $Result = 'No PIM role settings were found for Privileged Role Administrator.'
        } elseif ($Approval.isApprovalRequired -ne $true) {
            $Status = 'Failed'
            $Result = 'Activating Privileged Role Administrator does not require approval. Configure approval in PIM role settings for Privileged Role Administrator.'
        } elseif ($Approvers.Count -eq 0) {
            $Status = 'Failed'
            $Result = 'Activating Privileged Role Administrator requires approval, but no approver is set.'
        } else {
            $Status = 'Passed'
            $Result = "Activating Privileged Role Administrator requires approval from $($Approvers.Count) approver(s)."
        }

        Add-CippTestResult -TenantFilter $Tenant -TestId 'CIS_5_3_5' -TestType 'Identity' -Status $Status -ResultMarkdown $Result -Risk 'High' -Name 'Approval is required for Privileged Role Administrator activation' -UserImpact 'Medium' -ImplementationEffort 'Medium' -Category 'Privileged Access'
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        Add-CippTestResult -TenantFilter $Tenant -TestId 'CIS_5_3_5' -TestType 'Identity' -Status 'Failed' -ResultMarkdown "Test failed: $($ErrorMessage.NormalizedError)" -Risk 'High' -Name 'Approval is required for Privileged Role Administrator activation' -UserImpact 'Medium' -ImplementationEffort 'Medium' -Category 'Privileged Access'
    }
}
