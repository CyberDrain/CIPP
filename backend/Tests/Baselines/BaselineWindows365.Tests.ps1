# Windows 365 user setting and provisioning policy baselines: the licence gate (Windows 365 plans are matched by the
# CPC_ prefix), what each hook grades, and the writes each executor sends. Assigning replaces every existing
# assignment, so the executors always send the full group list.

BeforeAll {
    $script:RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $Baselines = Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public'

    function Get-CIPPBaselineCacheRows { [CmdletBinding()] param($TenantFilter, $Type, $CollectorType, $CollectorArgs, $Fields) }
    function Test-CIPPBaselineCacheCollected { param($TenantFilter, $Type) $true }
    function Resolve-CIPPBaselineDirectoryReference { param($TenantFilter, $Kind, $Reference, $NameMatch) }
    function New-GraphGetRequest { param($uri, $tenantid) }
    function New-GraphPOSTRequest { param($uri, $tenantid, $type, $body, $AddedHeaders) }

    . (Join-Path $Baselines 'Helpers/Get-CIPPBaselineAssignmentGroupState.ps1')
    . (Join-Path $Baselines 'PrepareHooks/Get-CIPPBaselineWindows365UserSettingState.ps1')
    . (Join-Path $Baselines 'PrepareHooks/Get-CIPPBaselineWindows365ProvisioningPolicyState.ps1')
    . (Join-Path $Baselines 'Executors/Invoke-CIPPBaselineWindows365UserSetting.ps1')
    . (Join-Path $Baselines 'Executors/Invoke-CIPPBaselineWindows365ProvisioningPolicy.ps1')

    $script:GroupA = '68bd0dae-d6c6-48be-8639-d5372f8158ab'
    $script:GroupB = 'e4bc8ffc-d2c1-49de-9530-4f6aa8b05dd7'
    function New-GroupLookup {
        param([hashtable]$Matches = @{}, [string]$Reason = '')
        $ById = @{ $script:GroupA = [PSCustomObject]@{ id = $script:GroupA; displayName = 'Cloud PC users' }; $script:GroupB = [PSCustomObject]@{ id = $script:GroupB; displayName = 'Cloud PC admins' } }
        @{ Matches = $Matches; Failed = @{}; ById = $ById; Missing = @(); Reason = $Reason }
    }
    function New-Assignment([string]$GroupId) { [PSCustomObject]@{ target = [PSCustomObject]@{ groupId = $GroupId } } }
    function New-Item([hashtable]$Variables) { [PSCustomObject]@{ Variables = [PSCustomObject]$Variables } }
}

Describe 'Windows 365 user setting: grading' {
    BeforeEach {
        $script:Settings = @([PSCustomObject]@{
                id = 'us-1'; displayName = 'Standard users'; localAdminEnabled = $false; resetEnabled = $true
                restorePointSetting = [PSCustomObject]@{ frequencyType = 'default'; userRestoreEnabled = $true }
                assignments = @(New-Assignment $script:GroupA)
            })
        Mock Get-CIPPBaselineCacheRows { $script:Settings }
        Mock Resolve-CIPPBaselineDirectoryReference { New-GroupLookup -Matches @{ 'Cloud PC users' = @([PSCustomObject]@{ id = $script:GroupA }) } }
    }

    It 'grades the setting it finds by name, reading a never-changed 12 hour frequency as twelveHours' {
        $State = Get-CIPPBaselineWindows365UserSettingState -TenantFilter 'contoso.com' -Item (New-Item @{ DisplayName = 'Standard users'; ResetEnabled = $true; UserRestoreEnabled = $true; RestorePointFrequency = 'twelveHours' })

        $State.Current.settingExists | Should -BeTrue
        $State.Current.restorePointFrequency | Should -Be 'twelveHours'
        foreach ($Property in $State.Expected.PSObject.Properties.Name) { $State.Current.$Property | Should -Be $State.Expected.$Property -Because $Property }
    }

    It 'reports a setting that does not exist yet' {
        $State = Get-CIPPBaselineWindows365UserSettingState -TenantFilter 'contoso.com' -Item (New-Item @{ DisplayName = 'Admins' })
        $State.Current.settingExists | Should -BeFalse
    }

    It 'leaves the restore point frequency ungraded when the baseline does not set it' {
        $State = Get-CIPPBaselineWindows365UserSettingState -TenantFilter 'contoso.com' -Item (New-Item @{ DisplayName = 'Standard users' })
        $State.Expected.PSObject.Properties.Name | Should -Not -Contain 'restorePointFrequency'
        $State.Current.restorePointFrequency | Should -Be 'twelveHours'
    }

    It 'grades the assigned groups only when the baseline names some, and carries their ids' {
        $Without = Get-CIPPBaselineWindows365UserSettingState -TenantFilter 'contoso.com' -Item (New-Item @{ DisplayName = 'Standard users' })
        $Without.Expected.PSObject.Properties.Name | Should -Not -Contain 'groups'
        $Without.Current.groupIds | Should -BeNullOrEmpty

        $With = Get-CIPPBaselineWindows365UserSettingState -TenantFilter 'contoso.com' -Item (New-Item @{ DisplayName = 'Standard users'; Groups = ' Cloud PC users ' })
        $With.Expected.groups | Should -Be "Cloud PC users ($script:GroupA)"
        $With.Current.groups | Should -Be "Cloud PC users ($script:GroupA)"
        $With.Current.groupIds | Should -Be @($script:GroupA)
    }

    It 'refuses to grade a group name that matches more than one group' {
        Mock Resolve-CIPPBaselineDirectoryReference { New-GroupLookup -Matches @{ 'Cloud PC users' = @([PSCustomObject]@{ id = $script:GroupA }, [PSCustomObject]@{ id = $script:GroupB }) } }
        $State = Get-CIPPBaselineWindows365UserSettingState -TenantFilter 'contoso.com' -Item (New-Item @{ DisplayName = 'Standard users'; Groups = 'Cloud PC users' })
        $State.Current | Should -BeNullOrEmpty
        $State.ConfigError | Should -BeTrue
        $State.NoDataReason | Should -BeLike "*matches 2 groups*"
    }

    It 'has no data when the cache was never collected' {
        Mock Get-CIPPBaselineCacheRows { @() }
        Mock Test-CIPPBaselineCacheCollected { $false }
        (Get-CIPPBaselineWindows365UserSettingState -TenantFilter 'contoso.com' -Item (New-Item @{ DisplayName = 'Standard users' })).Current | Should -BeNullOrEmpty
    }
}

Describe 'Windows 365 user setting: remediation' {
    BeforeEach {
        $script:Calls = [System.Collections.Generic.List[object]]::new()
        Mock New-GraphPOSTRequest { $script:Calls.Add([PSCustomObject]@{ Uri = $uri; Type = $type; Body = ($body | ConvertFrom-Json) }); [PSCustomObject]@{ id = 'us-new' } }
        $script:Remediate = [PSCustomObject]@{ displayName = 'Standard users'; localAdminEnabled = $true; resetEnabled = $false; restorePointFrequency = 'sixHours'; userRestoreEnabled = $true }
    }

    It 'updates an existing setting, sending its name as Windows 365 requires, then assigns exactly the configured groups' {
        Mock New-GraphGetRequest { [PSCustomObject]@{ id = 'us-1'; displayName = 'Standard users' } }

        Invoke-CIPPBaselineWindows365UserSetting -Remediate $script:Remediate -TenantFilter 'contoso.com' -Current ([PSCustomObject]@{ groupIds = @($script:GroupA, $script:GroupB) })

        $script:Calls[0].Type | Should -Be 'PATCH'
        $script:Calls[0].Uri | Should -BeLike '*/userSettings/us-1'
        $script:Calls[0].Body.displayName | Should -Be 'Standard users'
        $script:Calls[0].Body.localAdminEnabled | Should -BeTrue
        $script:Calls[0].Body.restorePointSetting.frequencyType | Should -Be 'sixHours'
        $script:Calls[1].Uri | Should -BeLike '*/userSettings/us-1/assign'
        @($script:Calls[1].Body.assignments.target.groupId) | Should -Be @($script:GroupA, $script:GroupB)
        $script:Calls[1].Body.assignments[0].target.'@odata.type' | Should -Be 'microsoft.graph.cloudPcManagementGroupAssignmentTarget'
    }

    It 'keeps the current restore point frequency when the baseline does not set one' {
        Mock New-GraphGetRequest { [PSCustomObject]@{ id = 'us-1'; displayName = 'Standard users' } }
        $script:Remediate.PSObject.Properties.Remove('restorePointFrequency')

        Invoke-CIPPBaselineWindows365UserSetting -Remediate $script:Remediate -TenantFilter 'contoso.com' -Current ([PSCustomObject]@{ restorePointFrequency = 'fourHours'; groupIds = $null })

        $script:Calls[0].Body.restorePointSetting.frequencyType | Should -Be 'fourHours'
    }

    It 'creates a missing setting and assigns the new one' {
        Mock New-GraphGetRequest { [PSCustomObject]@{ id = 'other'; displayName = 'Admins' } }

        Invoke-CIPPBaselineWindows365UserSetting -Remediate $script:Remediate -TenantFilter 'contoso.com' -Current ([PSCustomObject]@{ groupIds = @($script:GroupA) })

        $script:Calls[0].Type | Should -Be 'POST'
        $script:Calls[0].Uri | Should -BeLike '*/userSettings'
        $script:Calls[1].Uri | Should -BeLike '*/userSettings/us-new/assign'
    }

    It 'leaves assignments alone when the baseline names no groups' {
        Mock New-GraphGetRequest { [PSCustomObject]@{ id = 'us-1'; displayName = 'Standard users' } }
        Invoke-CIPPBaselineWindows365UserSetting -Remediate $script:Remediate -TenantFilter 'contoso.com' -Current ([PSCustomObject]@{ groupIds = $null })
        $script:Calls.Count | Should -Be 1
        $script:Calls[0].Type | Should -Be 'PATCH'
    }
}

Describe 'Windows 365 provisioning policy: grading' {
    BeforeEach {
        $script:Policies = @([PSCustomObject]@{
                id = 'pp-1'; displayName = 'Standard Cloud PCs'; description = ''; imageId = 'MicrosoftWindowsDesktop_windows-ent-cpc_win11-25h2-ent-cpc-m365'
                enableSingleSignOn = $true; cloudPcNamingTemplate = 'CPC-%USERNAME:4%-%RAND:5%'; windowsSetting = [PSCustomObject]@{ locale = 'en-US' }
                domainJoinConfigurations = @([PSCustomObject]@{ domainJoinType = 'azureADJoin'; regionName = 'automatic'; geographicLocationType = 'europe' })
                assignments = @()
            })
        Mock Get-CIPPBaselineCacheRows { $script:Policies }
    }

    It 'grades image, sign-on, geography and a configured language' {
        $State = Get-CIPPBaselineWindows365ProvisioningPolicyState -TenantFilter 'contoso.com' -Item (New-Item @{ DisplayName = 'Standard Cloud PCs'; ImageId = 'microsoftwindowsdesktop_windows-ent-cpc_win11-25h2-ent-cpc-m365'; Geography = 'europe'; EnableSingleSignOn = $true; Locale = 'en-US' })

        foreach ($Property in $State.Expected.PSObject.Properties.Name) { $State.Current.$Property | Should -Be $State.Expected.$Property -Because $Property }
        $State.Expected.PSObject.Properties.Name | Should -Not -Contain 'namingTemplate'
        $State.Expected.PSObject.Properties.Name | Should -Not -Contain 'description'
    }

    It 'grades the naming template and description only when the baseline sets them' {
        $State = Get-CIPPBaselineWindows365ProvisioningPolicyState -TenantFilter 'contoso.com' -Item (New-Item @{ DisplayName = 'Standard Cloud PCs'; ImageId = 'x'; Geography = 'usEast'; NamingTemplate = 'W365-%RAND:6%'; Description = 'Standard' })
        $State.Expected.namingTemplate | Should -Be 'W365-%RAND:6%'
        $State.Current.namingTemplate | Should -Be 'CPC-%USERNAME:4%-%RAND:5%'
        $State.Current.geography | Should -Be 'europe'
        $State.Expected.geography | Should -Be 'usEast'
    }

    It 'refuses to grade a <Case> policy, which Microsoft Entra join would break' -ForEach @(
        @{ Case = 'hybrid joined'; Join = [PSCustomObject]@{ domainJoinType = 'hybridAzureADJoin'; onPremisesConnectionId = 'anc-1' } }
        @{ Case = 'Azure network connection'; Join = [PSCustomObject]@{ domainJoinType = 'azureADJoin'; onPremisesConnectionId = 'anc-1' } }
    ) {
        $script:Policies[0].domainJoinConfigurations = @($Join)
        $State = Get-CIPPBaselineWindows365ProvisioningPolicyState -TenantFilter 'contoso.com' -Item (New-Item @{ DisplayName = 'Standard Cloud PCs'; ImageId = 'x'; Geography = 'europe' })
        $State.Current | Should -BeNullOrEmpty
        $State.ConfigError | Should -BeTrue
        $State.NoDataReason | Should -BeLike '*hybrid join or an Azure network connection*'
    }

    It 'leaves the Windows language ungraded when the baseline does not set it' {
        $State = Get-CIPPBaselineWindows365ProvisioningPolicyState -TenantFilter 'contoso.com' -Item (New-Item @{ DisplayName = 'Standard Cloud PCs'; ImageId = 'x'; Geography = 'europe' })
        $State.Expected.PSObject.Properties.Name | Should -Not -Contain 'locale'
        $State.Current.locale | Should -Be 'en-US'
    }

    It 'is a settings error without an image or geography' {
        (Get-CIPPBaselineWindows365ProvisioningPolicyState -TenantFilter 'contoso.com' -Item (New-Item @{ DisplayName = 'Standard Cloud PCs'; ImageId = 'x' })).ConfigError | Should -BeTrue
    }
}

Describe 'Windows 365 provisioning policy: remediation' {
    BeforeEach {
        $script:Calls = [System.Collections.Generic.List[object]]::new()
        Mock New-GraphPOSTRequest { $script:Calls.Add([PSCustomObject]@{ Uri = $uri; Type = $type; Body = ($body | ConvertFrom-Json); Headers = $AddedHeaders }); [PSCustomObject]@{ id = 'pp-new' } }
        $script:Remediate = [PSCustomObject]@{ displayName = 'Standard Cloud PCs'; imageId = 'img'; geography = 'europe'; locale = 'en-GB'; enableSingleSignOn = $true; namingTemplate = 'W365-%RAND:6%' }
    }

    It 'creates a missing policy as a dedicated, Entra joined policy in the geography' {
        Mock New-GraphGetRequest { @() }

        Invoke-CIPPBaselineWindows365ProvisioningPolicy -Remediate $script:Remediate -TenantFilter 'contoso.com' -Current ([PSCustomObject]@{ groupIds = @($script:GroupA) })

        $Create = $script:Calls[0]
        $Create.Type | Should -Be 'POST'
        $Create.Body.provisioningType | Should -Be 'dedicated'
        $Create.Body.imageType | Should -Be 'gallery'
        $Create.Body.cloudPcNamingTemplate | Should -Be 'W365-%RAND:6%'
        $Create.Body.domainJoinConfigurations[0].domainJoinType | Should -Be 'azureADJoin'
        $Create.Body.domainJoinConfigurations[0].regionName | Should -Be 'automatic'
        $Create.Body.domainJoinConfigurations[0].regionGroup | Should -Be 'automatic'
        $Create.Body.domainJoinConfigurations[0].geographicLocationType | Should -Be 'europe'
        $Create.Headers.Prefer | Should -Be 'include-unknown-enum-members'
        $script:Calls[1].Uri | Should -BeLike '*/provisioningPolicies/pp-new/assign'
    }

    It 'leaves the Windows language alone when the baseline does not set it' {
        Mock New-GraphGetRequest { [PSCustomObject]@{ id = 'pp-1'; displayName = 'Standard Cloud PCs' } }
        $script:Remediate.PSObject.Properties.Remove('locale')
        Invoke-CIPPBaselineWindows365ProvisioningPolicy -Remediate $script:Remediate -TenantFilter 'contoso.com' -Current ([PSCustomObject]@{ geography = 'europe'; groupIds = $null })
        $script:Calls[0].Body.PSObject.Properties.Name | Should -Not -Contain 'windowsSetting'
    }

    It 'updates an existing policy without touching its join settings when the geography already matches' {
        Mock New-GraphGetRequest { [PSCustomObject]@{ id = 'pp-1'; displayName = 'Standard Cloud PCs' } }

        Invoke-CIPPBaselineWindows365ProvisioningPolicy -Remediate $script:Remediate -TenantFilter 'contoso.com' -Current ([PSCustomObject]@{ geography = 'europe'; groupIds = $null })

        $script:Calls.Count | Should -Be 1
        $script:Calls[0].Type | Should -Be 'PATCH'
        $script:Calls[0].Body.windowsSetting.locale | Should -Be 'en-GB'
        $script:Calls[0].Body.PSObject.Properties.Name | Should -Not -Contain 'domainJoinConfigurations'
        $script:Calls[0].Body.PSObject.Properties.Name | Should -Not -Contain 'provisioningType'
    }

    It 'sends the join settings when the geography differs' {
        Mock New-GraphGetRequest { [PSCustomObject]@{ id = 'pp-1'; displayName = 'Standard Cloud PCs' } }
        Invoke-CIPPBaselineWindows365ProvisioningPolicy -Remediate $script:Remediate -TenantFilter 'contoso.com' -Current ([PSCustomObject]@{ geography = 'usEast'; groupIds = $null })
        $script:Calls[0].Body.domainJoinConfigurations[0].geographicLocationType | Should -Be 'europe'
    }
}

Describe 'Windows 365 baselines: licence gate' {
    BeforeAll {
        function Write-LogMessage { param($API, $tenant, $message, $Sev, $LogData) }
        function Set-CippBaselineRunContext { param($RunId) }
        function Get-CippTable { param($tablename) @{} }
        function ConvertTo-CIPPODataFilterValue { param($Value, $Type) "$Value" }
        function Get-CIPPAzDataTableEntity { param($Filter) }
        function Remove-CIPPAzDataTableEntity { param($Entity, [switch]$Force) }
        function Add-CIPPBaselineHistoryEvent { param($TenantFilter, $Standard, $Mode, $TriggeredBy, $Outcome, $Detail, $RunId, $Remediated) }
        function Set-CIPPBaselineResult { param($Result, $Prior, $RunId, $Detail) }
        function Send-CIPPBaselineAlert { param($Result) }
        function New-CIPPDbRequest { param($TenantFilter, $Type, $Fields) }
        function Get-CIPPTextReplacement { param($TenantFilter, $Text, [switch]$EscapeForJson) $Text }
        function Get-CIPPTenantCapabilities { param($TenantFilter) }
        function Get-CIPPBaselineDefinition { param($Name) }
        function Wait-CIPPBaselineCacheReady { param($TenantFilter, $Definition, $RunId) $false }
        function Get-CippException { param($Exception) }
        . (Join-Path $script:RepoRoot 'Modules/CIPPCore/Public/Get-CIPPIntuneCompareExclusions.ps1')
        . (Join-Path $script:RepoRoot 'Modules/CIPPCore/Public/Compare-CIPPIntuneObject.ps1')
        . (Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public/Helpers/Get-CIPPBaselineCommand.ps1')
        . (Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public/Helpers/Expand-CIPPBaselineToken.ps1')
        . (Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public/Helpers/Invoke-CIPPBaselineStandard.ps1')
        $script:Definition = Get-Content (Join-Path $script:RepoRoot 'Config/BaselineStandards/Intune Standards/Windows365UserSetting.json') -Raw | ConvertFrom-Json
    }
    BeforeEach {
        Mock Get-CIPPBaselineDefinition { $script:Definition }
        Mock Get-CIPPAzDataTableEntity { @() }
        Mock Set-CIPPBaselineResult {}
        Mock Add-CIPPBaselineHistoryEvent {}
        Mock Send-CIPPBaselineAlert {}
        Mock Write-LogMessage {}
        Mock Get-CIPPBaselineWindows365UserSettingState { @{ Expected = [PSCustomObject]@{ settingExists = $true }; Current = [PSCustomObject]@{ settingExists = $true } } }
    }

    It 'runs for a tenant whose Windows 365 plan name ends in a zero-width space' {
        Mock Get-CIPPTenantCapabilities { [PSCustomObject]@{ INTUNE_A = $true; "CPC_E_8C_32GB_512GB$([char]0x200B)" = $true } }

        $Result = Invoke-CIPPBaselineStandard -Item @{ TenantFilter = 'contoso.com'; Standard = 'Windows365UserSetting#a1'; BaseName = 'Windows365UserSetting'; Variables = [PSCustomObject]@{ DisplayName = 'Standard users' }; Tiers = @() } -Mode 'compare'

        $Result.Outcome | Should -Not -Be 'Skipped-License'
        Should -Invoke Get-CIPPBaselineWindows365UserSettingState -Times 1 -Exactly
    }

    It 'skips a tenant without Windows 365' {
        Mock Get-CIPPTenantCapabilities { [PSCustomObject]@{ INTUNE_A = $true } }

        $Result = Invoke-CIPPBaselineStandard -Item @{ TenantFilter = 'contoso.com'; Standard = 'Windows365UserSetting#a1'; BaseName = 'Windows365UserSetting'; Variables = [PSCustomObject]@{ DisplayName = 'Standard users' }; Tiers = @() } -Mode 'compare'

        $Result.Outcome | Should -Be 'Skipped-License'
        Should -Invoke Get-CIPPBaselineWindows365UserSettingState -Times 0 -Exactly
    }
}
