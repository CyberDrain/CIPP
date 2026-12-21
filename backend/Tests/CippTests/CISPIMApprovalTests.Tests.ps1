# Pester tests for Invoke-CippTestCIS_5_3_4 (Global Administrator) and Invoke-CippTestCIS_5_3_5
# (Privileged Role Administrator).
#
# Both tests looked up their role and then ignored it: any directory-role PIM policy that
# required approval passed them, whatever role it belonged to. They now read the named role's
# policy (by template id, which PIM policy assignments carry as roleDefinitionId) and also
# require approvers, as the CIS audit does.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    function Get-CIPPTestData { [CmdletBinding()] param($TenantFilter, $Type) }
    function Add-CippTestResult { [CmdletBinding()] param($TenantFilter, $TestId, $TestType, $Status, $ResultMarkdown, $Risk, $Name, $UserImpact, $ImplementationEffort, $Category) }
    function Get-CippException { [CmdletBinding()] param($Exception) @{ NormalizedError = $Exception.Exception.Message } }

    . (Join-Path $RepoRoot 'Modules/CIPPTests/Public/Tests/CIS/Identity/Invoke-CippTestCIS_5_3_4.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPTests/Public/Tests/CIS/Identity/Invoke-CippTestCIS_5_3_5.ps1')
    $script:Tenant = 'contoso.onmicrosoft.com'

    function New-PolicyRow {
        param([string]$RoleId, [bool]$ApprovalRequired, [object[]]$Approvers = @())
        [PSCustomObject]@{
            policyId         = "DirectoryRole_tenant_$RoleId"
            roleDefinitionId = $RoleId
            scopeId          = '/'
            scopeType        = 'DirectoryRole'
            rules            = @(
                [PSCustomObject]@{ id = 'Expiration_EndUser_Assignment'; setting = $null }
                [PSCustomObject]@{
                    id      = 'Approval_EndUser_Assignment'
                    setting = [PSCustomObject]@{
                        isApprovalRequired = $ApprovalRequired
                        approvalStages     = @([PSCustomObject]@{ primaryApprovers = $Approvers })
                    }
                }
            )
        }
    }
    $script:Approver = [PSCustomObject]@{ '@odata.type' = '#microsoft.graph.singleUser'; userId = '11111111-0000-0000-0000-000000000001' }
    # The old tests also read the Roles cache; feeding it keeps them grading instead of throwing.
    $script:Roles = @(
        [PSCustomObject]@{ id = 'r1'; displayName = 'Global Administrator'; roleTemplateId = '62e90394-69f5-4237-9190-012177145e10' }
        [PSCustomObject]@{ id = 'r2'; displayName = 'Privileged Role Administrator'; roleTemplateId = 'e8611ab8-c189-46e8-94e1-60213ab1f814' }
    )
}

Describe 'CIS PIM approval tests' -ForEach @(
    @{ Fn = 'Invoke-CippTestCIS_5_3_4'; Id = 'CIS_5_3_4'; RoleId = '62e90394-69f5-4237-9190-012177145e10'; OtherId = 'e8611ab8-c189-46e8-94e1-60213ab1f814' }
    @{ Fn = 'Invoke-CippTestCIS_5_3_5'; Id = 'CIS_5_3_5'; RoleId = 'e8611ab8-c189-46e8-94e1-60213ab1f814'; OtherId = '62e90394-69f5-4237-9190-012177145e10' }
) {
    BeforeEach {
        Mock Add-CippTestResult { }
        Mock Get-CIPPTestData { $script:Policies } -ParameterFilter { $Type -eq 'RoleManagementPolicies' }
        Mock Get-CIPPTestData { $script:Roles } -ParameterFilter { $Type -eq 'Roles' }
    }

    It '<Fn> passes when its role requires approval with an approver' {
        $script:Policies = @(New-PolicyRow -RoleId $RoleId -ApprovalRequired $true -Approvers @($script:Approver))

        & $Fn -Tenant $script:Tenant

        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Passed' -and $TestId -eq $Id }
    }

    It '<Fn> fails when only another role requires approval' {
        $script:Policies = @(
            New-PolicyRow -RoleId $OtherId -ApprovalRequired $true -Approvers @($script:Approver)
            New-PolicyRow -RoleId $RoleId -ApprovalRequired $false
        )

        & $Fn -Tenant $script:Tenant

        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Failed' -and $ResultMarkdown -like '*does not require approval*' }
    }

    It '<Fn> fails when approval is off even though an approver is set' {
        $script:Policies = @(New-PolicyRow -RoleId $RoleId -ApprovalRequired $false -Approvers @($script:Approver))

        & $Fn -Tenant $script:Tenant

        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Failed' -and $ResultMarkdown -like '*does not require approval*' }
    }

    It '<Fn> fails when approval is required but no approver is set' {
        $script:Policies = @(New-PolicyRow -RoleId $RoleId -ApprovalRequired $true)

        & $Fn -Tenant $script:Tenant

        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Failed' -and $ResultMarkdown -like '*approver*' }
    }

    It '<Fn> fails when the role has no policy row' {
        $script:Policies = @(New-PolicyRow -RoleId $OtherId -ApprovalRequired $true -Approvers @($script:Approver))

        & $Fn -Tenant $script:Tenant

        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Failed' -and $ResultMarkdown -like '*No PIM role settings were found*' }
    }

    It '<Fn> is skipped when the cache is empty' {
        $script:Policies = $null

        & $Fn -Tenant $script:Tenant

        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Skipped' }
    }
}
