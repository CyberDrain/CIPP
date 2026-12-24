function Invoke-CippTestE8_Admin_10 {
    <#
    .SYNOPSIS
    ACSC Essential Eight (Restrict Admin Privileges, ML3) - PIM activation requires approval for Global Administrator and Privileged Role Administrator
    #>
    param($Tenant)
    $Common = @{ TenantFilter = $Tenant; TestId = 'E8_Admin_10'; TestType = 'Identity'; Name = 'PIM activation requires approval for Global Administrator and Privileged Role Administrator'; Risk = 'High'; UserImpact = 'Medium'; ImplementationEffort = 'Low'; Category = 'E8 ML3 - Restrict Admin Privileges' }
    try {
        if (-not (Test-CIPPStandardLicense -StandardName 'E8_Admin_10' -TenantFilter $Tenant -Preset PIM -SkipLog)) {
            Add-CippTestResult @Common -Status 'Unlicensed' -ResultMarkdown 'This tenant is not licensed for Privileged Identity Management. Required capabilities: AAD_PREMIUM_P2, Entra_Identity_Governance.'
            return
        }
        $Policies = Get-CIPPTestData -TenantFilter $Tenant -Type 'RoleManagementPolicies'
        if (-not $Policies) {
            Add-CippTestResult @Common -Status 'Skipped' -ResultMarkdown 'PIM role settings not found in the cache. PIM role settings need Microsoft Entra ID P2; refresh the cache for this tenant.'
            return
        }

        $Failed = 0
        # PIM policy assignments carry the built-in role's template id as roleDefinitionId.
        $Rows = foreach ($Role in @(
                @{ Name = 'Global Administrator'; Id = '62e90394-69f5-4237-9190-012177145e10' }
                @{ Name = 'Privileged Role Administrator'; Id = 'e8611ab8-c189-46e8-94e1-60213ab1f814' }
            )) {
            $Policy = $Policies.Where({ $_.roleDefinitionId -eq $Role.Id }, 'First')[0]
            $Approval = if ($Policy) { $Policy.rules.Where({ $_.id -eq 'Approval_EndUser_Assignment' }, 'First')[0].setting }
            $Approvers = @($Approval.approvalStages.primaryApprovers).Where({ $_ })
            $State = if (-not $Policy) { '❌ No PIM role settings found' }
            elseif ($Approval.isApprovalRequired -ne $true) { '❌ Approval not required' }
            elseif ($Approvers.Count -eq 0) { '❌ Approval required but no approver set' }
            else { "✅ Approval required ($($Approvers.Count) approver(s))" }
            if ($State -like '❌*') { $Failed++ }
            "| $($Role.Name) | $State |"
        }

        $Status = if ($Failed -eq 0) { 'Passed' } else { 'Failed' }
        $Summary = if ($Failed -eq 0) { 'Activating Global Administrator and Privileged Role Administrator requires approval.' } else { 'Activating Global Administrator or Privileged Role Administrator does not require approval from a named approver. Configure approval in PIM > Microsoft Entra roles > Settings.' }
        Add-CippTestResult @Common -Status $Status -ResultMarkdown "$Summary`n`n| Role | Activation approval |`n| :--- | :--- |`n$($Rows -join "`n")"
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        Add-CippTestResult @Common -Status 'Failed' -ResultMarkdown "Test failed: $($ErrorMessage.NormalizedError)"
    }
}
