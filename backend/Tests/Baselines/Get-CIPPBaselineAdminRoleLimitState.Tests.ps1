# AdminRoleLimit compares how many accounts hold a role with the configured maximum. Each test pins one
# rule that decides who counts, or one case that must not be reported as compliant. The role members helper
# and the engine run for real, only storage is stubbed.

BeforeAll {
    $script:RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    function Write-LogMessage { param($API, $tenant, $message, $Sev, $LogData) }
    function Get-CIPPBaselineDefinition { param($Name) }
    function Get-CippTable { param($tablename) @{} }
    function ConvertTo-CIPPODataFilterValue { param($Value, $Type) "$Value" }
    function Get-CIPPAzDataTableEntity { param($Filter) }
    function Set-CIPPBaselineResult { param($Result, $Prior, $RunId, $Detail) }
    function Get-CippBaselineRunContext { }
    function Add-CIPPAzDataTableEntity { param($Entity, [switch]$Force) }
    function Get-CIPPTextReplacement { param($TenantFilter, $Text, [switch]$EscapeForJson) $Text }
    function New-CIPPDbRequest { param($TenantFilter, $Type, $Fields) $script:Cache[$Type] }
    function Get-CIPPTestData { param($TenantFilter, $Type) $script:Cache[$Type] }
    function Get-CIPPBaselineCacheRows { param($TenantFilter, $Type, $Fields) $script:Cache[$Type] }
    function Test-CIPPBaselineCacheCollected { param($TenantFilter, $Type) $null -ne $script:Cache[$Type] }
    function Test-CIPPStandardLicense { param($StandardName, $TenantFilter, $Preset, [switch]$SkipLog) $script:HasPIM }

    foreach ($File in 'CIPPCore/Public/Get-CippDbRoleMembers', 'CIPPCore/Public/Get-CIPPIntuneCompareExclusions', 'CIPPCore/Public/Compare-CIPPIntuneObject',
        'CIPPBaselines/Public/Helpers/Get-CIPPBaselineCommand', 'CIPPBaselines/Public/Helpers/Expand-CIPPBaselineToken', 'CIPPBaselines/Public/Helpers/Invoke-CIPPBaselineStandard',
        'CIPPBaselines/Public/Helpers/Send-CIPPBaselineAlert',
        'CIPPBaselines/Public/PrepareHooks/Get-CIPPBaselineAdminRoleLimitState') {
        . (Join-Path $script:RepoRoot "Modules/$File.ps1")
    }
    $script:Definition = Get-Content (Join-Path $script:RepoRoot 'Config/BaselineStandards/Entra (AAD) Standards/AdminRoleLimit.json') -Raw | ConvertFrom-Json
    $script:RoleId = '62e90394-69f5-4237-9190-012177145e10'

    function New-Principal {
        param($Id, $Type = 'user')
        [pscustomobject]@{
            '@odata.type' = "#microsoft.graph.$Type"; id = $Id; displayName = "Name $Id"
            userPrincipalName = $(if ($Type -eq 'user') { "$Id@contoso.com" }); appId = $(if ($Type -eq 'servicePrincipal') { "app-$Id" })
        }
    }
    function Invoke-Standard {
        param($Maximum = 1, $CountApps = $true, $Role = $script:RoleId)
        Invoke-CIPPBaselineStandard -Mode 'compare' -Item @{
            TenantFilter = 'contoso.onmicrosoft.com'; Standard = 'AdminRoleLimit#x'; BaseName = 'AdminRoleLimit'; Tiers = @(); AlertEnabled = $true; RemediateEnabled = $true
            # The editor saves picker options as label/value and numbers as text.
            Variables = [pscustomobject]@{ role = [pscustomobject]@{ label = 'Role name'; value = $Role }; maximumAccounts = "$Maximum"; countApps = $CountApps }
        }
    }
}

Describe 'AdminRoleLimit' {
    BeforeEach {
        Mock Get-CIPPBaselineDefinition { $script:Definition }
        Mock Set-CIPPBaselineResult { }
        Mock Send-CIPPBaselineAlert { }
        Mock Get-CIPPAzDataTableEntity { }
        $script:HasPIM = $false
        $script:Cache = @{
            Roles = @([pscustomobject]@{ roleTemplateId = $script:RoleId; members = @((New-Principal 'a'), (New-Principal 'b'), (New-Principal 'tool' 'servicePrincipal')) })
        }
    }

    It 'is compliant at the maximum' {
        (Invoke-Standard -Maximum 3).Status | Should -Be 'Compliant'
    }

    It 'lists every account as its own deviation above the maximum' {
        $Result = Invoke-Standard -Maximum 2

        $Result.Status | Should -Be 'Drift'
        $Result.AlertEvent | Should -Be 'Drift'
        $Result.Diff.Property | Should -Be @('Name a (a@contoso.com)', 'Name b (b@contoso.com)', 'Name tool (app-tool)')
        $Result.Diff.ReceivedValue | Should -Be @('User, active', 'User, active', 'App, active')
    }

    It 'leaves apps out when they are not counted' {
        (Invoke-Standard -Maximum 2 -CountApps $false).Status | Should -Be 'Compliant'
    }

    It 'reports an account added after the others were accepted' {
        Mock Get-CIPPAzDataTableEntity {
            [pscustomobject]@{ RowKey = 'AdminRoleLimit~x'; Status = 'Accepted'; LastRun = 1; AcceptedPaths = '{"Name a (a@contoso.com)":{"verdict":"accept"},"Name tool (app-tool)":{"verdict":"accept"}}' }
        }
        $Result = Invoke-Standard

        $Result.Status | Should -Be 'Partially Accepted'
        $Result.Diff.Property | Should -Be 'Name b (b@contoso.com)'
    }

    It 'counts PIM eligible accounts, and an account with two assignments once' {
        $script:Cache.RoleEligibilitySchedules = @(foreach ($Id in 'a', 'c') { [pscustomobject]@{ roleDefinitionId = $script:RoleId; principalId = $Id; principal = New-Principal $Id } })
        $script:Cache.RoleAssignmentScheduleInstances = @(1, 2 | ForEach-Object { [pscustomobject]@{ roleDefinitionId = $script:RoleId; assignmentType = 'Assigned'; principalId = 'b'; principal = New-Principal 'b' } })

        (Invoke-Standard -Maximum 4).Status | Should -Be 'Compliant'
        $Result = Invoke-Standard -Maximum 3
        @($Result.Diff).Count | Should -Be 4
        $Result.CurrentValue.'Name c (c@contoso.com)' | Should -Be 'User, PIM eligible'
    }

    It 'counts the members of a group instead of the group, or the group when they are unknown' {
        $script:Cache.Roles[0].members = @((New-Principal 'a'), (New-Principal 'known' 'group'), (New-Principal 'unknown' 'group'))
        $script:Cache.Groups = @([pscustomobject]@{ id = 'known'; members = @((New-Principal 'a'), (New-Principal 'd')) }, [pscustomobject]@{ id = 'unknown'; members = $null })

        $Result = Invoke-Standard
        $Result.Diff.Property | Should -Be @('Name a (a@contoso.com)', 'Name d (d@contoso.com)', 'Name unknown (unknown)')
        $Result.CurrentValue.'Name a (a@contoso.com)' | Should -Be 'User, active'
        $Result.CurrentValue.'Name d (d@contoso.com)' | Should -Be 'User, active through the group Name known'
    }

    It 'counts the users who are PIM eligible for a group holding the role' {
        $script:HasPIM = $true
        $script:Cache.Roles[0].members = @(New-Principal 'group' 'group')
        $script:Cache.Groups = @([pscustomobject]@{ id = 'group'; members = @(New-Principal 'a') })
        $script:Cache.RoleEligibilitySchedules = @()
        $script:Cache.PIMGroupEligibilitySchedules = @(foreach ($Row in @('group', 'member', 'a'), @('group', 'member', 'c'), @('group', 'owner', 'owner'), @('other', 'member', 'd')) {
                [pscustomobject]@{ groupId = $Row[0]; accessId = $Row[1]; status = 'Provisioned'; eligibleUsers = @(New-Principal $Row[2] | Select-Object id, displayName, userPrincipalName) }
            })

        $Result = Invoke-Standard
        $Result.Diff.Property | Should -Be @('Name a (a@contoso.com)', 'Name c (c@contoso.com)')
        $Result.Diff.ReceivedValue | Should -Be @('User, active through the group Name group', 'User, PIM eligible through the group Name group')

        # What is cached still counts when the licence lookup fails.
        $script:HasPIM = $false
        @((Invoke-Standard).Diff).Count | Should -Be 2
    }

    It 'shows an account as active when it is also eligible' {
        $script:Cache.Roles[0].members = @((New-Principal 'group' 'group'), (New-Principal 'b'))
        $script:Cache.Groups = @([pscustomobject]@{ id = 'group'; members = @(New-Principal 'a') })
        $script:Cache.RoleEligibilitySchedules = @([pscustomobject]@{ roleDefinitionId = $script:RoleId; principalId = 'a'; principal = New-Principal 'a' })
        $script:Cache.PIMGroupEligibilitySchedules = @([pscustomobject]@{ groupId = 'group'; accessId = 'member'; eligibleUsers = @(New-Principal 'b' | Select-Object id, displayName, userPrincipalName) })

        (Invoke-Standard).Diff.ReceivedValue | Should -Be @('User, active through the group Name group', 'User, active')
    }

    It 'does not count a principal of another tenant' {
        $script:Cache.RoleAssignmentScheduleInstances = @([pscustomobject]@{ roleDefinitionId = $script:RoleId; assignmentType = 'Assigned'; principalId = 'partner'; principal = $null })
        (Invoke-Standard -Maximum 3).Status | Should -Be 'Compliant'
    }

    It 'is compliant for a role nobody was ever assigned' {
        (Invoke-Standard -Maximum 0 -Role 'other-role').Status | Should -Be 'Compliant'
    }

    It 'is never compliant when <Case>' -ForEach @(
        @{ Case = 'roles were not collected'; Status = 'No Data'; Change = { $script:Cache.Roles = $null } }
        @{ Case = 'the members could not be read'; Status = 'Error'; Change = { $script:Cache.Roles[0].members = $null } }
        @{ Case = 'PIM eligibility was not collected on a licensed tenant'; Status = 'Error'; Change = { $script:HasPIM = $true } }
        @{ Case = 'PIM eligibility of a group was not collected on a licensed tenant'; Status = 'Error'; Change = {
                $script:HasPIM = $true
                $script:Cache.RoleEligibilitySchedules = @()
                $script:Cache.Roles[0].members = @(New-Principal 'group' 'group')
            }
        }
    ) {
        & $Change
        (Invoke-Standard -Maximum 5).Status | Should -Be $Status
    }
}

Describe 'AdminRoleLimit alert' {
    It 'names the whole account <Name>' -ForEach @(@{ Name = 'Name a (a@contoso.com)' }, @{ Name = 'Contoso.GitHubSync (app-tool)' }) {
        Mock Get-CIPPBaselineDefinition { $script:Definition }
        Mock Add-CIPPAzDataTableEntity { $script:Alert = $Entity }

        Send-CIPPBaselineAlert -Result ([pscustomobject]@{ AlertEvent = 'Drift'; Item = @{ BaseName = 'AdminRoleLimit'; Standard = 'AdminRoleLimit#x' }; Diff = @([pscustomobject]@{ Property = $Name; ReceivedValue = 'User, active' }) })

        ($script:Alert.Differences | ConvertFrom-Json).Property | Should -Be $Name
    }
}
