BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    function Get-CIPPJITAdminApprovalRequirement { param($Roles, $TenantFilter) }
    function Write-LogMessage { param($headers, $API, $tenant, $message, $Sev, $LogData) }
    function New-GraphGetRequest { param($uri, $tenantid) }
    function New-GraphPOSTRequest { param($uri, $tenantid, $type, $body) }
    function Set-CIPPUserJITAdminProperties { param($TenantFilter, $UserId, [switch]$Enabled, $Expiration, $StartDate, [switch]$Clear, $Reason, $CreatedBy) }
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Functions/Test-IsGuid.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Set-CIPPUserJITAdmin.ps1')

    $Role = '62e90394-69f5-4237-9190-012177145e10'
    $Role2 = '29232cdf-9323-42fd-ade2-1d097af3e4de'
    $Group = '22222222-2222-2222-2222-222222222222'
    $Refused = 'Insufficient privileges to complete the operation.'
    $NotFound = "Resource 'x' does not exist or one of its queried reference-property objects are not present."

    function Invoke-JIT {
        param($Action, $Roles = @($Role), $Groups = @($Group), $Expiration = (Get-Date).AddDays(1))
        Set-CIPPUserJITAdmin -TenantFilter 'contoso.com' -User @{ UserPrincipalName = 'jit@contoso.com' } -Roles $Roles -Groups $Groups -Action $Action -Expiration $Expiration -Reason 'test'
    }
}

Describe 'Set-CIPPUserJITAdmin refused changes' {
    BeforeEach {
        $script:MemberOf = @()
        $script:Enabled = $true
        Mock Get-CIPPJITAdminApprovalRequirement { }
        Mock Write-LogMessage { }
        Mock Set-CIPPUserJITAdminProperties { }
        Mock New-GraphPOSTRequest { }
        Mock New-GraphGetRequest { [pscustomobject]@{ id = 'user-1'; userPrincipalName = 'jit@contoso.com'; displayName = 'JIT'; accountEnabled = $script:Enabled } }
        Mock New-GraphGetRequest { $script:MemberOf } -ParameterFilter { $uri -like '*/memberOf' }
    }

    Context 'adding' {
        It '<Action> fails the task, names what was refused and still marks the user' -ForEach @(
            @{ Action = 'AddRoles'; Path = '*/directoryRoles(roleTemplateId=*/members/*'; Named = '*Failed to add role 62e90394-69f5-4237-9190-012177145e10: Insufficient privileges*' }
            @{ Action = 'AddGroups'; Path = '*/groups/*'; Named = '*Failed to add group 22222222-2222-2222-2222-222222222222: Insufficient privileges*' }
            @{ Action = 'AddRolesAndGroups'; Path = '*/members/*'; Named = '*Failed to add role *; Failed to add group *' }
        ) {
            Mock New-GraphPOSTRequest { throw $Refused } -ParameterFilter { $uri -like $Path }
            { Invoke-JIT $Action } | Should -Throw $Named
            Should -Invoke Set-CIPPUserJITAdminProperties -Times 1 -Exactly -ParameterFilter { $Enabled }
            Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $Sev -eq 'Error' -and $LogData.Reason -eq 'test' }
            Should -Invoke Write-LogMessage -Times 0 -Exactly -ParameterFilter { $Sev -eq 'Info' }
        }

        It 'adds the other roles when one is refused' {
            Mock New-GraphPOSTRequest { throw $Refused } -ParameterFilter { $uri -like "*$Role*" }
            { Invoke-JIT 'AddRoles' -Roles $Role, $Role2 } | Should -Throw "*$Role*"
            Should -Invoke New-GraphPOSTRequest -Times 1 -Exactly -ParameterFilter { $uri -like "*'$Role2')/members/*" }
        }

        It '<Action> succeeds when the user is already a member' -ForEach @(
            @{ Action = 'AddRoles' }, @{ Action = 'AddGroups' }, @{ Action = 'AddRolesAndGroups' }
        ) {
            Mock New-GraphPOSTRequest { throw 'This user is already a member of this group.' } -ParameterFilter { $uri -like '*/members/*' }
            Invoke-JIT $Action | Should -BeLike 'Added *'
        }

        It 'succeeds when Graph refuses the add but the user already has the access' {
            $script:MemberOf = @([pscustomobject]@{ id = $Group }, [pscustomobject]@{ id = 'role-object'; roleTemplateId = $Role })
            Mock New-GraphPOSTRequest { throw $Refused } -ParameterFilter { $uri -like '*/members/*' }
            Invoke-JIT 'AddRolesAndGroups' | Should -BeLike 'Added *'
        }

        It 'reports a group that no longer exists as a failed add' {
            Mock New-GraphPOSTRequest { throw $NotFound } -ParameterFilter { $uri -like '*/members/*' }
            { Invoke-JIT 'AddGroups' } | Should -Throw '*Failed to add group*'
        }

        It '<Action> fails the task when the account cannot be enabled' -ForEach @(@{ Action = 'AddRoles' }, @{ Action = 'AddRolesAndGroups' }) {
            $script:Enabled = $false
            Mock New-GraphPOSTRequest { throw $Refused } -ParameterFilter { $type -eq 'PATCH' }
            { Invoke-JIT $Action } | Should -Throw '*Failed to enable the account*'
        }

        It '<Action> still marks the user and reports the refusals when the account state cannot be read' -ForEach @(@{ Action = 'AddRoles' }, @{ Action = 'AddRolesAndGroups' }) {
            Mock New-GraphPOSTRequest { throw $Refused } -ParameterFilter { $uri -like '*/members/*' }
            Mock New-GraphGetRequest { throw 'Service unavailable' } -ParameterFilter { $uri -like '*accountEnabled' }
            { Invoke-JIT $Action } | Should -Throw '*Failed to add role *Failed to enable the account: Service unavailable*'
            Should -Invoke Set-CIPPUserJITAdminProperties -Times 1 -Exactly -ParameterFilter { $Enabled }
        }

        It '<Action> grants nothing when it is run again after the end date' -ForEach @(
            @{ Action = 'AddRoles' }, @{ Action = 'AddGroups' }, @{ Action = 'AddRolesAndGroups' }
        ) {
            { Invoke-JIT $Action -Expiration (Get-Date).AddMinutes(-1) } | Should -Throw '*was not run: the access window ended*'
            Should -Invoke New-GraphPOSTRequest -Times 0 -Exactly
            Should -Invoke Set-CIPPUserJITAdminProperties -Times 0 -Exactly
        }
    }

    Context 'removing' {
        It '<Action> fails the task and keeps the JIT status while access remains' -ForEach @(
            @{ Action = 'RemoveRoles'; Named = '*Failed to remove role *' }
            @{ Action = 'RemoveGroups'; Named = '*Failed to remove group *' }
            @{ Action = 'RemoveRolesAndGroups'; Named = '*Failed to remove role *; Failed to remove group *' }
        ) {
            $script:MemberOf = @([pscustomobject]@{ id = $Group }, [pscustomobject]@{ id = 'role-object'; roleTemplateId = $Role })
            Mock New-GraphPOSTRequest { throw $Refused } -ParameterFilter { $type -eq 'DELETE' }
            { Invoke-JIT $Action } | Should -Throw $Named
            Should -Invoke Set-CIPPUserJITAdminProperties -Times 0 -Exactly
        }

        It 'removes the other groups when one is refused' {
            $Other = '33333333-3333-3333-3333-333333333333'
            $script:MemberOf = @([pscustomobject]@{ id = $Group })
            Mock New-GraphPOSTRequest { throw $Refused } -ParameterFilter { $uri -like "*$Group*" }
            { Invoke-JIT 'RemoveGroups' -Groups $Group, $Other } | Should -Throw "*$Group*"
            Should -Invoke New-GraphPOSTRequest -Times 1 -Exactly -ParameterFilter { $uri -like "*$Other*" }
        }

        It '<Action> clears the JIT status when the access is already gone' -ForEach @(
            @{ Action = 'RemoveRoles' }, @{ Action = 'RemoveGroups' }, @{ Action = 'RemoveRolesAndGroups' }
        ) {
            Mock New-GraphPOSTRequest { throw $NotFound } -ParameterFilter { $type -eq 'DELETE' }
            Invoke-JIT $Action | Should -BeLike 'Removed *'
            Should -Invoke Set-CIPPUserJITAdminProperties -Times 1 -Exactly -ParameterFilter { $Clear }
        }

        It 'clears the JIT status when Graph refuses the removal of a membership the user never got' {
            Mock New-GraphPOSTRequest { throw 'Cannot Update a mail-enabled security groups and or distribution list.' } -ParameterFilter { $type -eq 'DELETE' }
            Invoke-JIT 'RemoveGroups' | Should -BeLike 'Removed *'
            Should -Invoke Set-CIPPUserJITAdminProperties -Times 1 -Exactly -ParameterFilter { $Clear }
        }

        It 'keeps the JIT status when the memberships cannot be read after a refusal' {
            Mock New-GraphPOSTRequest { throw $Refused } -ParameterFilter { $type -eq 'DELETE' }
            Mock New-GraphGetRequest { throw 'Service unavailable' } -ParameterFilter { $uri -like '*/memberOf' }
            { Invoke-JIT 'RemoveGroups' } | Should -Throw '*Failed to remove group*'
            Should -Invoke Set-CIPPUserJITAdminProperties -Times 0 -Exactly
        }

        It '<Action> still runs after the end date' -ForEach @(
            @{ Action = 'RemoveRoles' }, @{ Action = 'RemoveGroups' }, @{ Action = 'RemoveRolesAndGroups' }
        ) {
            Invoke-JIT $Action -Expiration (Get-Date).AddMinutes(-1) | Should -BeLike 'Removed *'
            Should -Invoke Set-CIPPUserJITAdminProperties -Times 1 -Exactly -ParameterFilter { $Clear }
        }

        It 'RemoveRoles leaves the groups alone' {
            Invoke-JIT 'RemoveRoles' | Should -BeLike 'Removed admin roles*'
            Should -Invoke New-GraphPOSTRequest -Times 0 -Exactly -ParameterFilter { $uri -like '*/groups/*' }
        }
    }
}
