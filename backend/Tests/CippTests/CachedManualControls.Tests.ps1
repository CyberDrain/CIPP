# Tests that used to report "This is a task performed manually" and now grade from the nightly cache.
# Settings Catalog fixtures use the exact setting definition ids Microsoft returns from
# /deviceManagement/configurationSettings, so a pattern that drifts from the real id fails here.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
    $Tests = Join-Path $RepoRoot 'Modules/CIPPTests/Public'
    foreach ($File in @(
            'Helpers/Get-CippIntuneSettingInstance.ps1', 'Helpers/Test-E8IntuneSetting.ps1', 'Helpers/Get-CippTestPrivilegedApp.ps1', 'Helpers/ConvertTo-CippMarkdownCell.ps1'
            'Tests/E8/Devices/Invoke-CippTestE8_AppHard_02.ps1', 'Tests/E8/Identity/Invoke-CippTestE8_Backup_03.ps1'
            'Tests/E8/Devices/Invoke-CippTestE8_Macro_06.ps1', 'Tests/E8/Devices/Invoke-CippTestE8_Macro_07.ps1'
            'Tests/E8/Devices/Invoke-CippTestE8_PatchApp_01.ps1', 'Tests/E8/Devices/Invoke-CippTestE8_AppCtrl_04.ps1'
            'Tests/E8/Devices/Invoke-CippTestE8_PatchOS_05.ps1', 'Tests/E8/Identity/Invoke-CippTestE8_Admin_09.ps1'
            'Tests/E8/Identity/Invoke-CippTestE8_Admin_10.ps1', 'Tests/E8/Identity/Invoke-CippTestE8_Admin_13.ps1'
            'Tests/CIS/Identity/Invoke-CippTestCIS_5_1_2_4.ps1', 'Tests/CIS/Identity/Invoke-CippTestCIS_5_2_4_1.ps1'
            'Tests/SMB1001/Devices/Invoke-CippTestSMB1001_1_9.ps1'
        )) { . (Join-Path $Tests $File) }
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/AppPermissions/Get-CIPPRiskyPermissionCatalog.ps1')
    $script:OldRoot = $env:CIPPRootPath
    $env:CIPPRootPath = $RepoRoot

    function Get-CIPPTestData { param($TenantFilter, $Type) $script:Data[$Type] }
    function Get-CIPPDbItem { param($TenantFilter, $Type, [switch]$CountsOnly) $script:Counts[$Type] }
    function Test-CIPPStandardLicense { param($StandardName, $TenantFilter, $Preset, [switch]$SkipLog) $script:Licensed }
    function Add-CippTestResult { param($TenantFilter, $TestId, $TestType, $Status, $ResultMarkdown, $Risk, $Name, $UserImpact, $ImplementationEffort, $Category) $script:Result = @{ TestId = $TestId; TestType = $TestType; Status = $Status; Markdown = "$ResultMarkdown" } }
    function Get-CippException { param($Exception) @{ NormalizedError = $Exception.Exception.Message } }

    function New-Choice($Id, $Value, $Children = @()) {
        [pscustomobject]@{ settingDefinitionId = $Id; choiceSettingValue = [pscustomobject]@{ value = "$Id$Value"; children = @($Children) } }
    }
    function New-Policy($Instances, [switch]$Unassigned) {
        $Assignments = if ($Unassigned) { @() } else { @([pscustomobject]@{ target = [pscustomobject]@{ '@odata.type' = '#microsoft.graph.allDevicesAssignmentTarget' } }) }
        [pscustomobject]@{ name = 'Fixture policy'; platforms = 'windows10'; technologies = 'mdm'; assignments = $Assignments; settings = @(foreach ($I in $Instances) { [pscustomobject]@{ settingInstance = $I } }) }
    }
    $script:OtherPolicy = New-Policy @(New-Choice 'device_vendor_msft_policy_config_defender_allowrealtimemonitoring' '_1')

    function New-Instances($Settings, [switch]$Bad) {
        $BadIndex = [Math]::Min(1, $Settings.Count - 1)
        for ($i = 0; $i -lt $Settings.Count; $i++) {
            $S = $Settings[$i]
            $Choice = New-Choice $S.Id $(if ($Bad -and $i -eq $BadIndex) { $S.Bad } else { $S.Good })
            if ($S.Parent) { New-Choice $S.Parent '_1' @($Choice) } else { $Choice }
        }
    }
}

BeforeDiscovery {
    $Macro = '~l_security~l_trustcenter_l_blockmacroexecutionfrominternet'
    $Scan = 'user_vendor_msft_policy_config_office16v2~policy~l_microsoftofficesystem~l_securitysettings_l_macroruntimescanscope'
    $script:Cases = @(
        @{ Fn = 'Invoke-CippTestE8_AppHard_02'; Settings = @(@{ Id = 'device_vendor_msft_policy_config_internetexplorer_disableinternetexplorerapp_v2'; Good = '_1'; Bad = '_0' }) }
        @{ Fn = 'Invoke-CippTestE8_Backup_03'; Settings = @(@{ Id = 'device_vendor_msft_policy_config_onedrivengscv2.updates~policy~onedrivengsc_kfmoptinnowizard'; Good = '_1'; Bad = '_0' }) }
        @{ Fn = 'Invoke-CippTestE8_PatchApp_01'; Settings = @(@{ Id = 'device_vendor_msft_policy_config_office16v2~policy~l_microsoftofficemachine~l_updates_l_enableautomaticupdates'; Good = '_1'; Bad = '_0' }) }
        @{ Fn = 'Invoke-CippTestE8_AppCtrl_04'; Settings = @(@{ Id = 'device_vendor_msft_policy_config_virtualizationbasedtechnology_hypervisorenforcedcodeintegrity'; Good = '_2'; Bad = '_0' }) }
        @{ Fn = 'Invoke-CippTestE8_Macro_07'; Settings = @(@{ Id = "$($Scan)_l_macroruntimescanscopeenum"; Parent = $Scan; Good = '_2'; Bad = '_1' }) }
        @{ Fn = 'Invoke-CippTestE8_Macro_06'; Settings = @(
                @{ Id = "user_vendor_msft_policy_config_word16v2~policy~l_microsoftofficeword~l_wordoptions$Macro"; Good = '_1'; Bad = '_0' }
                @{ Id = "user_vendor_msft_policy_config_excel16v2~policy~l_microsoftofficeexcel~l_exceloptions$Macro"; Good = '_1'; Bad = '_0' }
                @{ Id = "user_vendor_msft_policy_config_ppt16v2~policy~l_microsoftofficepowerpoint~l_powerpointoptions$Macro"; Good = '_1'; Bad = '_0' }
            )
        }
    )
}

AfterAll { $env:CIPPRootPath = $script:OldRoot }

Describe 'E8 Settings Catalog tests' {
    BeforeEach { $script:Licensed = $true; $script:Counts = @{} }

    It '<Fn> passes when the setting is configured and assigned' -ForEach $Cases {
        $script:Data = @{ IntuneConfigurationPolicies = @($script:OtherPolicy, (New-Policy @(New-Instances $Settings))) }
        & $Fn -Tenant 'contoso.com'
        $script:Result.Status | Should -Be 'Passed'
    }

    It '<Fn> fails when the setting has a non-compliant value' -ForEach $Cases {
        $script:Data = @{ IntuneConfigurationPolicies = @(New-Policy @(New-Instances $Settings -Bad)) }
        & $Fn -Tenant 'contoso.com'
        $script:Result.Status | Should -Be 'Failed'
    }

    It '<Fn> fails when the policy is not assigned' -ForEach $Cases {
        $script:Data = @{ IntuneConfigurationPolicies = @(New-Policy @(New-Instances $Settings) -Unassigned) }
        & $Fn -Tenant 'contoso.com'
        $script:Result.Status | Should -Be 'Failed'
    }

    It '<Fn> asks for investigation when Intune does not configure it' -ForEach $Cases {
        $script:Data = @{ IntuneConfigurationPolicies = @($script:OtherPolicy) }
        & $Fn -Tenant 'contoso.com'
        $script:Result.Status | Should -Be 'Investigate'
    }

    It '<Fn> is skipped without cached policies' -ForEach $Cases {
        $script:Data = @{}
        & $Fn -Tenant 'contoso.com'
        $script:Result.Status | Should -Be 'Skipped'
    }

    It 'treats a null assignment entry as unassigned' {
        $Policy = New-Policy @(New-Choice 'device_vendor_msft_policy_config_internetexplorer_disableinternetexplorerapp_v2' '_1')
        $Policy.assignments = @($null)
        $script:Data = @{ IntuneConfigurationPolicies = @($Policy) }
        Invoke-CippTestE8_AppHard_02 -Tenant 'contoso.com'
        $script:Result.Status | Should -Be 'Failed'
    }

    It 'asks for investigation when only some Office apps block internet macros' {
        $Word = New-Choice 'user_vendor_msft_policy_config_word16v2~policy~l_microsoftofficeword~l_wordoptions~l_security~l_trustcenter_l_blockmacroexecutionfrominternet' '_1'
        $script:Data = @{ IntuneConfigurationPolicies = @(New-Policy @($Word)) }
        Invoke-CippTestE8_Macro_06 -Tenant 'contoso.com'
        $script:Result.Status | Should -Be 'Investigate'
        $script:Result.Markdown | Should -Match 'Excel\) \| \| ⚠️ Not configured'
    }

    It 'fails Macro_07 when macro runtime scanning is explicitly disabled' {
        $Parent = New-Choice 'user_vendor_msft_policy_config_office16v2~policy~l_microsoftofficesystem~l_securitysettings_l_macroruntimescanscope' '_0'
        $script:Data = @{ IntuneConfigurationPolicies = @(New-Policy @($Parent)) }
        Invoke-CippTestE8_Macro_07 -Tenant 'contoso.com'
        $script:Result.Status | Should -Be 'Failed'
    }

    It 'escapes pipes in policy names' {
        $Policy = New-Policy @(New-Choice 'device_vendor_msft_policy_config_internetexplorer_disableinternetexplorerapp_v2' '_1')
        $Policy.name = 'Contoso | Hardening'
        $script:Data = @{ IntuneConfigurationPolicies = @($Policy) }
        Invoke-CippTestE8_AppHard_02 -Tenant 'contoso.com'
        $script:Result.Markdown | Should -Match 'Contoso \\\| Hardening'
    }

    It 'keeps Backup_03 under the identity tests' {
        $script:Data = @{ IntuneConfigurationPolicies = @($script:OtherPolicy) }
        Invoke-CippTestE8_Backup_03 -Tenant 'contoso.com'
        $script:Result.TestType | Should -Be 'Identity'
    }
}

Describe 'E8_PatchOS_05 feature update profiles' {
    BeforeEach { $script:Licensed = $true; $script:Counts = @{} }

    It 'passes with an assigned profile on a supported release' {
        $script:Data = @{ IntuneWindowsFeatureUpdateProfiles = @([pscustomobject]@{ displayName = 'W11'; featureUpdateVersion = 'Windows 11, version 25H2'; endOfSupportDate = [datetime]::UtcNow.AddYears(1).ToString('o'); assignments = @([pscustomobject]@{ id = 'a' }) }) }
        Invoke-CippTestE8_PatchOS_05 -Tenant 'contoso.com'
        $script:Result.Status | Should -Be 'Passed'
    }

    It 'fails when the only profile targets a release out of support' {
        $script:Data = @{ IntuneWindowsFeatureUpdateProfiles = @([pscustomobject]@{ displayName = 'W10'; featureUpdateVersion = 'Windows 10, version 22H2'; endOfSupportDate = '2025-10-14T00:00:00Z'; assignments = @([pscustomobject]@{ id = 'a' }) }) }
        Invoke-CippTestE8_PatchOS_05 -Tenant 'contoso.com'
        $script:Result.Status | Should -Be 'Failed'
        $script:Result.Markdown | Should -Match 'out of support'
    }

    It 'fails when a profile exists but is not assigned' {
        $script:Data = @{ IntuneWindowsFeatureUpdateProfiles = @([pscustomobject]@{ displayName = 'W11'; featureUpdateVersion = 'Windows 11, version 25H2'; endOfSupportDate = [datetime]::UtcNow.AddYears(1).ToString('o'); assignments = @() }) }
        Invoke-CippTestE8_PatchOS_05 -Tenant 'contoso.com'
        $script:Result.Status | Should -Be 'Failed'
        $script:Result.Markdown | Should -Match 'Not assigned'
    }

    It 'fails when the profiles were collected and none exist' {
        $script:Data = @{}
        $script:Counts = @{ IntuneWindowsFeatureUpdateProfiles = [pscustomobject]@{ DataCount = 0 } }
        Invoke-CippTestE8_PatchOS_05 -Tenant 'contoso.com'
        $script:Result.Status | Should -Be 'Failed'
    }

    It 'is skipped when the profiles were never collected' {
        $script:Data = @{}
        Invoke-CippTestE8_PatchOS_05 -Tenant 'contoso.com'
        $script:Result.Status | Should -Be 'Skipped'
    }
}

Describe 'E8 PIM activation tests' {
    BeforeEach { $script:Licensed = $true; $script:Counts = @{} }

    BeforeAll {
        function New-PimPolicy($RoleId, [string[]]$EnabledRules, [bool]$AuthContext = $false, [bool]$Approval = $false) {
            [pscustomobject]@{ roleDefinitionId = $RoleId; rules = @(
                    [pscustomobject]@{ id = 'Enablement_EndUser_Assignment'; enabledRules = $EnabledRules }
                    [pscustomobject]@{ id = 'AuthenticationContext_EndUser_Assignment'; isEnabled = $AuthContext }
                    [pscustomobject]@{ id = 'Approval_EndUser_Assignment'; setting = [pscustomobject]@{ isApprovalRequired = $Approval; approvalStages = @([pscustomobject]@{ primaryApprovers = @(if ($Approval) { [pscustomobject]@{ userId = 'u1' } }) }) } }
                ) }
        }
        $script:Ga = '62e90394-69f5-4237-9190-012177145e10'
        $script:Pra = 'e8611ab8-c189-46e8-94e1-60213ab1f814'
        $script:Definitions = @(
            [pscustomobject]@{ templateId = $script:Ga; displayName = 'Global Administrator'; isPrivileged = $true }
            [pscustomobject]@{ templateId = $script:Pra; displayName = 'Privileged Role Administrator'; isPrivileged = $true }
            [pscustomobject]@{ templateId = 'reader'; displayName = 'Message Center Reader'; isPrivileged = $false }
        )
    }

    It 'Admin_09 passes when privileged roles need MFA (or an authentication context) and justification' {
        $script:Data = @{ RoleDefinitions = $script:Definitions; RoleManagementPolicies = @(
                New-PimPolicy $script:Ga @('MultiFactorAuthentication', 'Justification')
                New-PimPolicy $script:Pra @('Justification') -AuthContext $true
                New-PimPolicy 'reader' @()
            ) }
        Invoke-CippTestE8_Admin_09 -Tenant 'contoso.com'
        $script:Result.Status | Should -Be 'Passed'
    }

    It 'Admin_09 fails and names the privileged role without MFA' {
        $script:Data = @{ RoleDefinitions = $script:Definitions; RoleManagementPolicies = @(
                New-PimPolicy $script:Ga @('MultiFactorAuthentication', 'Justification')
                New-PimPolicy $script:Pra @('Justification')
            ) }
        Invoke-CippTestE8_Admin_09 -Tenant 'contoso.com'
        $script:Result.Status | Should -Be 'Failed'
        $script:Result.Markdown | Should -Match 'Privileged Role Administrator'
        $script:Result.Markdown | Should -Not -Match '\| Global Administrator'
    }

    It 'Admin_09 and Admin_10 are skipped without PIM data' -ForEach @(@{ Fn = 'Invoke-CippTestE8_Admin_09' }, @{ Fn = 'Invoke-CippTestE8_Admin_10' }) {
        $script:Data = @{ RoleDefinitions = $script:Definitions }
        & $Fn -Tenant 'contoso.com'
        $script:Result.Status | Should -Be 'Skipped'
    }

    It '<Fn> reports Unlicensed without PIM' -ForEach @(@{ Fn = 'Invoke-CippTestE8_Admin_09' }, @{ Fn = 'Invoke-CippTestE8_Admin_10' }) {
        $script:Licensed = $false
        $script:Data = @{}
        & $Fn -Tenant 'contoso.com'
        $script:Result.Status | Should -Be 'Unlicensed'
    }

    It 'Admin_10 passes only when both roles need approval from an approver' {
        $script:Data = @{ RoleManagementPolicies = @((New-PimPolicy $script:Ga @() -Approval $true), (New-PimPolicy $script:Pra @() -Approval $true)) }
        Invoke-CippTestE8_Admin_10 -Tenant 'contoso.com'
        $script:Result.Status | Should -Be 'Passed'

        $script:Data = @{ RoleManagementPolicies = @((New-PimPolicy $script:Ga @() -Approval $true), (New-PimPolicy $script:Pra @())) }
        Invoke-CippTestE8_Admin_10 -Tenant 'contoso.com'
        $script:Result.Status | Should -Be 'Failed'
    }
}

Describe 'E8_Admin_13 high-privilege apps' {
    BeforeEach { $script:Licensed = $true; $script:Counts = @{} }

    BeforeAll {
        $script:Sps = @(
            [pscustomobject]@{ id = 'graph'; appId = '00000003-0000-0000-c000-000000000000'; displayName = 'Microsoft Graph'; appOwnerOrganizationId = 'f8cdef31-a31e-4b4a-93e4-5f571e91255a' }
            [pscustomobject]@{ id = 'vendor'; appId = 'v1'; displayName = 'Vendor Sync App'; publisherName = 'Vendor'; appOwnerOrganizationId = '11111111-1111-1111-1111-111111111111' }
            [pscustomobject]@{ id = 'msapp'; appId = 'm1'; displayName = 'Microsoft First Party App'; appOwnerOrganizationId = 'f8cdef31-a31e-4b4a-93e4-5f571e91255a' }
        )
    }

    It 'asks for review of third-party apps holding critical permissions and leaves out Microsoft apps' {
        $script:Data = @{ ServicePrincipals = $script:Sps; AppRoleAssignments = @(
                [pscustomobject]@{ principalId = 'vendor'; resourceId = 'graph'; appRoleId = '9e3f62cf-ca93-4989-b6ce-bf83c28f9fe8' }
                [pscustomobject]@{ principalId = 'msapp'; resourceId = 'graph'; appRoleId = '9e3f62cf-ca93-4989-b6ce-bf83c28f9fe8' }
            ) }
        Invoke-CippTestE8_Admin_13 -Tenant 'contoso.com'
        $script:Result.Status | Should -Be 'Investigate'
        $script:Result.Markdown | Should -Match 'Vendor Sync App.*Critical.*RoleManagement.ReadWrite.Directory'
        $script:Result.Markdown | Should -Not -Match 'Microsoft First Party App'
    }

    It 'reports apps holding high-privilege delegated grants' {
        $script:Data = @{ ServicePrincipals = $script:Sps; OAuth2PermissionGrants = @([pscustomobject]@{ clientId = 'vendor'; resourceId = 'graph'; consentType = 'AllPrincipals'; scope = 'User.Read Directory.AccessAsUser.All' }) }
        Invoke-CippTestE8_Admin_13 -Tenant 'contoso.com'
        $script:Result.Status | Should -Be 'Investigate'
        $script:Result.Markdown | Should -Match 'Vendor Sync App.*\| Directory.AccessAsUser.All \|'
    }

    It 'passes when only Microsoft apps hold high-privilege permissions' {
        $script:Data = @{ ServicePrincipals = $script:Sps; AppRoleAssignments = @([pscustomobject]@{ principalId = 'msapp'; resourceId = 'graph'; appRoleId = '9e3f62cf-ca93-4989-b6ce-bf83c28f9fe8' }) }
        Invoke-CippTestE8_Admin_13 -Tenant 'contoso.com'
        $script:Result.Status | Should -Be 'Passed'
    }
}

Describe 'CIS Entra settings' {
    BeforeEach { $script:Licensed = $true; $script:Counts = @{} }

    It 'CIS_5_1_2_4 grades restrictNonAdminAccess' -ForEach @(
        @{ Value = 'true'; Expected = 'Passed' }
        @{ Value = 'false'; Expected = 'Failed' }
    ) {
        $script:Data = @{ EntraUxSettings = @([pscustomobject]@{ restrictNonAdminAccess = $Value }) }
        Invoke-CippTestCIS_5_1_2_4 -Tenant 'contoso.com'
        $script:Result.Status | Should -Be $Expected
    }

    It 'CIS_5_1_2_4 is skipped without cached settings' {
        $script:Data = @{}
        Invoke-CippTestCIS_5_1_2_4 -Tenant 'contoso.com'
        $script:Result.Status | Should -Be 'Skipped'
    }

    It 'CIS_5_2_4_1 passes when every member is enabled for SSPR, ignoring guests and admins' {
        $script:Data = @{ UserRegistrationDetails = @(
                [pscustomobject]@{ userPrincipalName = 'a@contoso.com'; userType = 'member'; isSsprEnabled = $true }
                [pscustomobject]@{ userPrincipalName = 'g@fabrikam.com'; userType = 'guest'; isSsprEnabled = $false }
                [pscustomobject]@{ userPrincipalName = 'admin@contoso.com'; userType = 'member'; isAdmin = $true; isSsprEnabled = $false }
            ) }
        Invoke-CippTestCIS_5_2_4_1 -Tenant 'contoso.com'
        $script:Result.Status | Should -Be 'Passed'
    }

    It 'CIS_5_2_4_1 fails and lists members not enabled' {
        $script:Data = @{ UserRegistrationDetails = @(
                [pscustomobject]@{ userPrincipalName = 'a@contoso.com'; userType = 'member'; isSsprEnabled = $true }
                [pscustomobject]@{ userPrincipalName = 'b@contoso.com'; userType = 'member'; isSsprEnabled = $false }
            ) }
        Invoke-CippTestCIS_5_2_4_1 -Tenant 'contoso.com'
        $script:Result.Status | Should -Be 'Failed'
        $script:Result.Markdown | Should -Match '1 of 2 non-admin member users[\s\S]*b@contoso.com'
    }

    It 'CIS_5_2_4_1 reports Unlicensed without Entra ID P1 and Skipped without cached data' {
        $script:Data = @{}
        $script:Licensed = $false
        Invoke-CippTestCIS_5_2_4_1 -Tenant 'contoso.com'
        $script:Result.Status | Should -Be 'Unlicensed'

        $script:Licensed = $true
        Invoke-CippTestCIS_5_2_4_1 -Tenant 'contoso.com'
        $script:Result.Status | Should -Be 'Skipped'
    }
}

Describe 'SMB1001_1_9 application control' {
    BeforeEach { $script:Licensed = $true; $script:Counts = @{} }

    It 'passes with an assigned App Control for Business policy and fails when unassigned' {
        $Instance = New-Choice 'device_vendor_msft_policy_config_applicationcontrol_policies_{policyguid}_policiesoptions' '_selected'
        $script:Data = @{ IntuneConfigurationPolicies = @(New-Policy @($Instance)) }
        Invoke-CippTestSMB1001_1_9 -Tenant 'contoso.com'
        $script:Result.Status | Should -Be 'Passed'

        $script:Data = @{ IntuneConfigurationPolicies = @(New-Policy @($Instance) -Unassigned) }
        Invoke-CippTestSMB1001_1_9 -Tenant 'contoso.com'
        $script:Result.Status | Should -Be 'Failed'
    }

    It 'fails without an application control policy and is skipped without cached policies' {
        $script:Data = @{ IntuneConfigurationPolicies = @($script:OtherPolicy) }
        Invoke-CippTestSMB1001_1_9 -Tenant 'contoso.com'
        $script:Result.Status | Should -Be 'Failed'

        $script:Data = @{}
        Invoke-CippTestSMB1001_1_9 -Tenant 'contoso.com'
        $script:Result.Status | Should -Be 'Skipped'
    }
}
