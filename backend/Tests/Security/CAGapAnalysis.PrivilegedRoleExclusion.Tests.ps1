# Pester tests for Test-CIPPCAGapPrivilegedRoleExclusion.
#
# An admin role exempt from the all-users MFA policy was rated Info, which the gap analysis drops, as soon as
# any other policy covered the role, including a report-only policy that enforces nothing.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    foreach ($Name in 'Test-CIPPCAGapPrivilegedRoleExclusion', 'New-CIPPCAGapFinding', 'Get-CIPPPrivilegedRoleTemplateIds') {
        . (Get-ChildItem -Path (Join-Path $RepoRoot 'Modules') -Recurse -Filter "$Name.ps1" -File | Select-Object -First 1).FullName
    }
    $script:UserAdmin = 'fe930be7-5e62-47db-91af-98c3a49a38b1'

    function New-MfaPolicy {
        param([string]$Name, [string]$State = 'enabled', [string[]]$IncludeUsers = @(), [string[]]$IncludeRoles = @(), [string[]]$ExcludeRoles = @(), [string[]]$Apps = @('All'))
        [pscustomobject]@{
            id            = $Name
            displayName   = $Name
            state         = $State
            conditions    = [pscustomobject]@{
                users        = [pscustomobject]@{ includeUsers = $IncludeUsers; includeRoles = $IncludeRoles; excludeRoles = $ExcludeRoles }
                applications = [pscustomobject]@{ includeApplications = $Apps; includeUserActions = @() }
            }
            grantControls = [pscustomobject]@{ builtInControls = @('mfa'); authenticationStrength = $null }
        }
    }
    function Get-Finding {
        param([object[]]$Policies)
        $Names = @{}
        foreach ($Role in Get-CIPPPrivilegedRoleTemplateIds -WithNames) { $Names["$($Role.Id)"] = $Role.DisplayName }
        Test-CIPPCAGapPrivilegedRoleExclusion -Context @{
            Policies = $Policies
            Enabled  = @($Policies | Where-Object { $_.state -eq 'enabled' })
            Data     = @{
                HighPrivilegeRoleNames = $Names
                CriticalRoleIds        = [System.Collections.Generic.HashSet[string]]@(Get-CIPPPrivilegedRoleTemplateIds -Set Critical)
                Reference              = [pscustomobject]@{ registerSecurityInfoAction = 'urn:user:registersecurityinfo' }
            }
        }
    }
    $script:Main = New-MfaPolicy -Name 'MFA for all users' -IncludeUsers 'All' -ExcludeRoles $script:UserAdmin
    $script:ReportOnly = New-MfaPolicy -Name 'MFA for admins (trial)' -State 'enabledForReportingButNotEnforced' -IncludeRoles $script:UserAdmin
    $script:Enforced = New-MfaPolicy -Name 'MFA for admins' -IncludeRoles $script:UserAdmin
}

Describe 'Test-CIPPCAGapPrivilegedRoleExclusion' {
    It 'reports the exemption when only a report-only policy covers the role' {
        $Finding = @(Get-Finding -Policies $script:Main, $script:ReportOnly)
        $Finding.Count | Should -Be 1
        $Finding[0].severity | Should -Be 'High'
        $Finding[0].title | Should -Be '1 privileged role(s) exempt from this policy'
        $Finding[0].description | Should -Match 'MFA for admins \(trial\).*report-only'
        $Finding[0].remediation | Should -Match 'Remove the exemption for User Administrator'
    }

    It 'rates the exemption Info when an enforced policy covers the role, also when a report-only one is listed first' {
        $Finding = @(Get-Finding -Policies $script:Main, $script:ReportOnly, $script:Enforced)
        $Finding[0].severity | Should -Be 'Info'
        $Finding[0].title | Should -Match 'covered elsewhere'
        $Finding[0].affectedPolicies | Should -Contain 'MFA for admins'
        $Finding[0].affectedPolicies | Should -Not -Contain 'MFA for admins (trial)'
    }

    It 'names a report-only policy without calling it the only one when several cover the role' {
        $Second = New-MfaPolicy -Name 'Second trial' -State 'enabledForReportingButNotEnforced' -IncludeRoles $script:UserAdmin
        $Finding = @(Get-Finding -Policies $script:Main, $script:ReportOnly, $Second)
        $Finding[0].severity | Should -Be 'High'
        $Finding[0].description | Should -Not -Match 'only other policy'
    }

    It 'accepts report-only cover for an exemption from a policy that is not enforced either' {
        $Trial = New-MfaPolicy -Name 'MFA for all users (trial)' -State 'enabledForReportingButNotEnforced' -IncludeUsers 'All' -ExcludeRoles $script:UserAdmin
        $Finding = @(Get-Finding -Policies $Trial, $script:ReportOnly)
        $Finding[0].severity | Should -Be 'Info'
        $Finding[0].description | Should -Match 'MFA for admins \(trial\) \(report-only\), does appear to cover'
    }

    It 'reports an exemption from an all-apps policy when the other policy covers a single app' {
        $Portal = New-MfaPolicy -Name 'MFA for admin portals' -IncludeRoles $script:UserAdmin -Apps 'MicrosoftAdminPortals'
        $Finding = @(Get-Finding -Policies $script:Main, $Portal)
        $Finding[0].severity | Should -Be 'High'
        $Finding[0].title | Should -Be '1 privileged role(s) exempt from this policy'
        $Finding[0].description | Should -Match 'from these roles for all of the same applications'
    }

    It 'accepts an all-apps policy as cover for an exemption from a single-app policy' {
        $Portal = New-MfaPolicy -Name 'MFA for admin portals' -IncludeUsers 'All' -ExcludeRoles $script:UserAdmin -Apps 'MicrosoftAdminPortals'
        $Finding = @(Get-Finding -Policies $Portal, $script:Enforced)
        $Finding[0].severity | Should -Be 'Info'
    }

    It 'still reports an exemption no other policy covers' {
        $Finding = @(Get-Finding -Policies $script:Main)
        $Finding[0].severity | Should -Be 'High'
        $Finding[0].description | Should -Match 'No other policy requires multifactor authentication from these roles'
    }
}
