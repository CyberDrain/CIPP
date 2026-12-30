# Copilot AI subprocessors and flex routing: the admin center read and write helpers, and both baselines through the real engine.

BeforeAll {
    $script:RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    Add-Type -Path (Join-Path $script:RepoRoot 'Shared/CIPPSharp/bin/CIPPSharp.dll')

    function Write-LogMessage { param($API, $tenant, $message, $Sev, $LogData, $headers) }
    function Set-CippBaselineRunContext { param($RunId) }
    function Update-CippQueueEntry { param($RowKey, $Status, $Name) }
    function Get-CippTable { param($tablename) @{} }
    function ConvertTo-CIPPODataFilterValue { param($Value, $Type) "$Value" }
    function Get-CIPPAzDataTableEntity { param($Filter) }
    function Remove-CIPPAzDataTableEntity { param($Entity, [switch]$Force) }
    function Add-CIPPBaselineHistoryEvent { param($TenantFilter, $Standard, $Mode, $TriggeredBy, $Outcome, $Detail, $RunId, $Remediated) }
    function Set-CIPPBaselineResult { param($Result, $Prior, $RunId, $Detail) }
    function Send-CIPPBaselineAlert { param($Result) }
    function Get-CIPPTextReplacement { param($TenantFilter, $Text, [switch]$EscapeForJson) $Text }
    function Get-CIPPTenantCapabilities { param($TenantFilter) }
    function Get-CIPPBaselineDefinition { param($Name) }
    function Wait-CIPPBaselineCacheReady { param($TenantFilter, $Definition, $RunId) $false }
    function Add-CIPPDbItem { param($TenantFilter, $Type, $Data, [switch]$AddCount) }
    function Get-CIPPBaselineCacheRows { param($TenantFilter, $Type) }
    function New-CIPPDbRequest { param($TenantFilter, $Type, $Fields) }
    function Test-CIPPBaselineCacheCollected { param($TenantFilter, $Type) $true }
    function New-GraphBulkRequest { param($tenantid, $Requests) }
    function New-GraphGetRequest { param($uri, $tenantid, $scope, $NoPagination) }
    function New-GraphPOSTRequest { param($uri, $tenantid, $scope, $type, $body) }
    function Resolve-CIPPBaselineDirectoryReference { param($TenantFilter, $Kind, $Reference) }

    foreach ($File in 'CIPPCore/Public/Get-CIPPIntuneCompareExclusions', 'CIPPCore/Public/Compare-CIPPIntuneObject', 'CIPPCore/Public/Get-CIPPCopilotAIProvider', 'CIPPCore/Public/Get-CIPPCopilotAIProviderCatalog',
        'CIPPCore/Public/Set-CIPPCopilotAIProvider', 'CIPPDB/Public/DBCache/Set-CIPPDBCacheCopilotAIProviders', 'CIPPDB/Public/DBCache/Set-CIPPDBCacheCopilotPolicySettings', 'CIPPBaselines/Public/Helpers/Get-CIPPBaselineCommand', 'CIPPBaselines/Public/Helpers/Expand-CIPPBaselineToken',
        'CIPPBaselines/Public/Helpers/Invoke-CIPPBaselineStandard', 'CIPPBaselines/Public/PrepareHooks/Get-CIPPBaselineCopilotAIProvidersState',
        'CIPPBaselines/Public/Executors/Invoke-CIPPBaselineCopilotAIProviders', 'CIPPBaselines/Public/Executors/Invoke-CIPPBaselineCopilotFlexRouting') {
        . (Join-Path $script:RepoRoot "Modules/$File.ps1")
    }

    $script:Tenant = 'contoso.onmicrosoft.com'
    $script:Definitions = @{}
    foreach ($Name in 'CopilotAIProviders', 'CopilotFlexRouting') { $script:Definitions[$Name] = Get-Content (Join-Path $script:RepoRoot "Config/BaselineStandards/Copilot (M365) Standards/$Name.json") -Raw | ConvertFrom-Json }
    $script:AnthropicId = 'P_bbef1ffa-25db-4bb9-870d-afb22f41a4e9'
    $script:OpenAIId = 'P_f3b6cc45-2449-496f-b679-29bd6d01ee82'
    $script:SpaceXAIId = 'P_44816c5d-5387-43ac-885d-c27378a2868a'

    function New-Providers {
        param([bool]$AllUsers = $true, $AllModels = $false, $Entities = @(), [switch]$NotEU, [switch]$SpaceXAI)
        $Anthropic = [PSCustomObject]@{ Identifier = $script:AnthropicId; DisplayName = 'Anthropic'; EnabledForAllUsers = $AllUsers; AllowAllAnthropicModels = $AllModels; Entities = $Entities; ConsentInfo = 'Terms'; Version = '1.0' }
        if ($NotEU) { $Anthropic.PSObject.Properties.Remove('AllowAllAnthropicModels') }
        [PSCustomObject]@{ CopilotModelsSettings = @(
                [PSCustomObject]@{ Identifier = $script:OpenAIId; DisplayName = 'OpenAI'; EnabledForAllUsers = $false; Entities = @() }
                $Anthropic
                if ($SpaceXAI) { [PSCustomObject]@{ Identifier = $script:SpaceXAIId; DisplayName = 'SpaceXSI'; EnabledForAllUsers = $false; Entities = @(); IsConfigured = $false } }
            )
        }
    }
    function Invoke-Standard {
        param($Variables, $Mode = 'compare', $Standard = 'CopilotAIProviders')
        Invoke-CIPPBaselineStandard -Mode $Mode -Item @{
            TenantFilter = $script:Tenant; Standard = $Standard; BaseName = $Standard
            Variables = [PSCustomObject]$Variables; Tiers = @(); AlertEnabled = $false; RemediateEnabled = $true
        }
    }
}

Describe 'Get-CIPPCopilotAIProvider' {
    It 'reads an EU tenant with the delegated admin center token' {
        Mock New-GraphGetRequest { New-Providers } -ParameterFilter { $uri -like '*/copilot3pmodels' }
        Mock New-GraphGetRequest { [PSCustomObject]@{ effectiveValue = $true; adminOverride = 'NotSet' } } -ParameterFilter { $uri -like '*/euflex' }
        $State = Get-CIPPCopilotAIProvider -TenantFilter $script:Tenant
        $State.anthropicAccess | Should -Be 'allUsers'
        $State.anthropicHosting | Should -Be 'withinEU'
        $State.openAIAccess | Should -Be 'noUsers'
        $State.flexRouting | Should -Be 'allowed'
        Should -Invoke New-GraphGetRequest -Times 2 -Exactly -ParameterFilter { $scope -eq 'https://admin.microsoft.com/.default' -and $tenantid -eq $script:Tenant }
    }

    It 'marks the EU-only settings as not applicable on other tenants' {
        Mock New-GraphGetRequest { New-Providers -NotEU } -ParameterFilter { $uri -like '*/copilot3pmodels' }
        Mock New-GraphGetRequest { throw 'Response status code does not indicate success: 400' } -ParameterFilter { $uri -like '*/euflex' }
        $State = Get-CIPPCopilotAIProvider -TenantFilter $script:Tenant
        $State.anthropicHosting | Should -Be 'notApplicable'
        $State.flexRouting | Should -Be 'notApplicable'
    }

    It 'reports flex routing as unreadable, not as outside the EU, when access is refused' {
        Mock New-GraphGetRequest { New-Providers } -ParameterFilter { $uri -like '*/copilot3pmodels' }
        Mock New-GraphGetRequest { throw 'Response status code does not indicate success: 403' } -ParameterFilter { $uri -like '*/euflex' }
        (Get-CIPPCopilotAIProvider -TenantFilter $script:Tenant).flexRouting | Should -Be 'unreadable'
    }

    It 'tells selected users apart from no users' {
        Mock New-GraphGetRequest { [PSCustomObject]@{ effectiveValue = $false } } -ParameterFilter { $uri -like '*/euflex' }
        Mock New-GraphGetRequest { New-Providers -AllUsers $false -Entities @([PSCustomObject]@{ Id = 'g1' }) } -ParameterFilter { $uri -like '*/copilot3pmodels' }
        (Get-CIPPCopilotAIProvider -TenantFilter $script:Tenant).anthropicAccess | Should -Be 'selectedUsers'
        Mock New-GraphGetRequest { New-Providers -AllUsers $false } -ParameterFilter { $uri -like '*/copilot3pmodels' }
        (Get-CIPPCopilotAIProvider -TenantFilter $script:Tenant).anthropicAccess | Should -Be 'noUsers'
    }

    It 'reads every offered provider and marks the others as not offered' {
        Mock New-GraphGetRequest { [PSCustomObject]@{ effectiveValue = $false } } -ParameterFilter { $uri -like '*/euflex' }
        Mock New-GraphGetRequest { New-Providers -SpaceXAI } -ParameterFilter { $uri -like '*/copilot3pmodels' }
        $State = Get-CIPPCopilotAIProvider -TenantFilter $script:Tenant
        $State.spaceXAIAccess | Should -Be 'noUsers'
        $State.deepSeekAccess | Should -Be 'notApplicable'
        @($State.deepSeekAccessEntities).Count | Should -Be 0
    }

    It 'keeps the selected users and groups for grading' {
        Mock New-GraphGetRequest { [PSCustomObject]@{ effectiveValue = $false } } -ParameterFilter { $uri -like '*/euflex' }
        Mock New-GraphGetRequest { New-Providers -AllUsers $false -Entities @([PSCustomObject]@{ entityId = 'g1'; entityType = 'Group' }) } -ParameterFilter { $uri -like '*/copilot3pmodels' }
        $State = Get-CIPPCopilotAIProvider -TenantFilter $script:Tenant
        $State.anthropicAccessEntities[0].entityId | Should -Be 'g1'
        $State.anthropicAccessEntities[0].entityType | Should -Be 'Group'
    }
}

Describe 'Set-CIPPDBCacheCopilotPolicySettings' {
    It 'writes one row with a fixed id, so a re-collect replaces it' {
        Mock New-GraphBulkRequest { [PSCustomObject]@{ id = 'allowWebSearch'; status = 200; body = [PSCustomObject]@{ value = '0'; policyId = 'p1' } } }
        Mock Add-CIPPDbItem { }
        Set-CIPPDBCacheCopilotPolicySettings -TenantFilter $script:Tenant
        Should -Invoke Add-CIPPDbItem -Times 1 -Exactly -ParameterFilter { @($Data).Count -eq 1 -and $Data[0].id -eq 'CopilotPolicySettings' -and $Data[0].allowWebSearch -eq '0' }
    }
}

Describe 'Set-CIPPDBCacheCopilotAIProviders' {
    It 'writes one row with a fixed id, so a re-collect replaces it' {
        Mock New-GraphGetRequest { New-Providers } -ParameterFilter { $uri -like '*/copilot3pmodels' }
        Mock New-GraphGetRequest { [PSCustomObject]@{ effectiveValue = $true } } -ParameterFilter { $uri -like '*/euflex' }
        Mock Add-CIPPDbItem { }
        Set-CIPPDBCacheCopilotAIProviders -TenantFilter $script:Tenant
        Should -Invoke Add-CIPPDbItem -Times 1 -Exactly -ParameterFilter { @($Data).Count -eq 1 -and $Data[0].id -eq 'CopilotAIProviders' }
    }
}

Describe 'Set-CIPPCopilotAIProvider' {
    BeforeEach {
        Mock Write-LogMessage { }
        Mock New-GraphPOSTRequest { }
    }

    It 'sends the whole provider back with only the requested change' {
        Mock New-GraphGetRequest { New-Providers -AllModels $true }
        Set-CIPPCopilotAIProvider -TenantFilter $script:Tenant -Access @{ anthropicAccess = 'noUsers' } | Should -Be 'Anthropic models in Copilot set to no users'
        Should -Invoke New-GraphPOSTRequest -Times 1 -Exactly -ParameterFilter {
            $Sent = $body | ConvertFrom-Json
            $uri -like '*/copilot3pmodels' -and $Sent.Identifier -eq $script:AnthropicId -and $Sent.EnabledForAllUsers -eq $false -and
            $Sent.AllowAllAnthropicModels -eq $true -and $Sent.ConsentInfo -eq 'Terms' -and $body -match '"Entities":\[\]'
        }
    }

    It 'writes only the OpenAI provider when only OpenAI changes' {
        Mock New-GraphGetRequest { New-Providers }
        Set-CIPPCopilotAIProvider -TenantFilter $script:Tenant -Access @{ openAIAccess = 'allUsers' } | Should -Be 'OpenAI models in Copilot set to all users'
        Should -Invoke New-GraphPOSTRequest -Times 1 -Exactly
        Should -Invoke New-GraphPOSTRequest -Times 1 -Exactly -ParameterFilter { $Sent = $body | ConvertFrom-Json; $Sent.Identifier -eq $script:OpenAIId -and $Sent.EnabledForAllUsers -eq $true }
    }

    It 'limits a provider to the named groups' {
        Mock New-GraphGetRequest { New-Providers -SpaceXAI }
        $Groups = @{ spaceXAIAccess = @([PSCustomObject]@{ id = 'g1'; displayName = 'Sales' }, [PSCustomObject]@{ id = 'g2'; displayName = 'IT' }) }
        Set-CIPPCopilotAIProvider -TenantFilter $script:Tenant -Access @{ spaceXAIAccess = 'selectedGroups' } -Groups $Groups | Should -Be 'SpaceXAI models in Copilot set to the groups Sales, IT'
        Should -Invoke New-GraphPOSTRequest -Times 1 -Exactly -ParameterFilter {
            $Sent = $body | ConvertFrom-Json
            $Sent.Identifier -eq $script:SpaceXAIId -and $Sent.EnabledForAllUsers -eq $false -and
            ($Sent.Entities.entityId -join ',') -eq 'g1,g2' -and (@($Sent.Entities.entityType | Select-Object -Unique) -join ',') -eq 'Group'
        }
    }

    It 'refuses <Case> without writing' -ForEach @(
        @{ Case = 'an unknown provider'; Access = @{ grokAccess = 'noUsers' } }
        @{ Case = 'an unknown value'; Access = @{ openAIAccess = 'someUsers' } }
        @{ Case = 'specific groups with no groups'; Access = @{ openAIAccess = 'selectedGroups' } }
        @{ Case = 'a provider the tenant is not offered'; Access = @{ deepSeekAccess = 'noUsers' } }
    ) {
        Mock New-GraphGetRequest { New-Providers }
        { Set-CIPPCopilotAIProvider -TenantFilter $script:Tenant -Access $Access } | Should -Throw -ExceptionType ([System.ArgumentException])
        Should -Invoke New-GraphPOSTRequest -Times 0 -Exactly
    }

    It 'refuses the hosting choice outside the EU without writing' {
        Mock New-GraphGetRequest { New-Providers -NotEU }
        { Set-CIPPCopilotAIProvider -TenantFilter $script:Tenant -AnthropicHosting 'withinEU' } | Should -Throw -ExceptionType ([System.ArgumentException])
        Should -Invoke New-GraphPOSTRequest -Times 0 -Exactly
    }

    It 'maps flex routing <Value> to <Sent>' -ForEach @(@{ Value = 'allowed'; Sent = 'Enabled' }, @{ Value = 'blocked'; Sent = 'Disabled' }, @{ Value = 'default'; Sent = 'NotSet' }) {
        $null = Set-CIPPCopilotAIProvider -TenantFilter $script:Tenant -FlexRouting $Value
        Should -Invoke New-GraphPOSTRequest -Times 1 -Exactly -ParameterFilter { $uri -like '*/euflex' -and ($body | ConvertFrom-Json).newValue -eq $Sent }
    }

    It 'names the missing role when Microsoft refuses the flex routing change' {
        Mock New-GraphPOSTRequest { throw '{"title":"Forbidden","status":403}' }
        { Set-CIPPCopilotAIProvider -TenantFilter $script:Tenant -FlexRouting 'blocked' } | Should -Throw '*AI Administrator*'
        Should -Invoke Write-LogMessage -Times 0 -Exactly
    }
}

Describe 'Copilot AI provider and flex routing baselines' {
    BeforeEach {
        Mock Get-CIPPBaselineDefinition { $script:Definitions[$Name] }
        Mock Get-CIPPAzDataTableEntity { @() }
        Mock Set-CIPPBaselineResult { }
        Mock Add-CIPPBaselineHistoryEvent { }
        Mock Write-LogMessage { }
        Mock Set-CIPPCopilotAIProvider { }
        $script:Row = [PSCustomObject]@{ anthropicAccess = 'allUsers'; anthropicHosting = 'withinEU'; openAIAccess = 'allUsers'; flexRouting = 'allowed' }
        Mock Get-CIPPBaselineCacheRows { $script:Row }
        Mock New-CIPPDbRequest { $script:Row }
    }

    It 'grades only the configured providers' {
        (Invoke-Standard @{ anthropicHosting = @{ label = 'x'; value = 'withinEU' } }).Compliant | Should -BeTrue
        $Result = Invoke-Standard @{ anthropicAccess = 'noUsers'; anthropicHosting = 'withinEU'; openAIAccess = 'noUsers' }
        @($Result.Diff).Property | Sort-Object | Should -Be @('anthropicAccess', 'openAIAccess')
    }

    It 'does not drift on the hosting choice outside the EU' {
        $script:Row.anthropicHosting = 'notApplicable'
        (Invoke-Standard @{ anthropicAccess = 'allUsers'; anthropicHosting = 'withinEU' }).Compliant | Should -BeTrue
    }

    It 'writes only the provider settings that differ' {
        $null = Invoke-Standard @{ anthropicAccess = 'allUsers'; openAIAccess = 'noUsers' } -Mode 'run'
        Should -Invoke Set-CIPPCopilotAIProvider -Times 1 -Exactly -ParameterFilter { $TenantFilter -eq $script:Tenant -and $Access.openAIAccess -eq 'noUsers' -and $Access.Count -eq 1 -and -not $AnthropicHosting -and -not $FlexRouting }
    }

    It 'does not drift on a provider the tenant is not offered' {
        $script:Row | Add-Member -NotePropertyName 'deepSeekAccess' -NotePropertyValue 'notApplicable'
        (Invoke-Standard @{ deepSeekAccess = 'noUsers' }).Compliant | Should -BeTrue
    }

    Context 'specific groups' {
        BeforeEach {
            Mock Resolve-CIPPBaselineDirectoryReference {
                $Found = @{}
                foreach ($Name in $Reference) { $Found[$Name] = @(@{ 'Sales' = [PSCustomObject]@{ id = 'g1'; displayName = 'Sales' }; 'IT' = [PSCustomObject]@{ id = 'g2'; displayName = 'IT' } }[$Name]).Where({ $_ }) }
                $Missing = @($Reference.Where({ -not $Found[$_] }))
                @{ Matches = $Found; Failed = @{}; Missing = $Missing; Reason = $Missing ? "the group $($Missing -join ', ') was not found" : '' }
            }
            $script:Row.anthropicAccess = 'selectedUsers'
            $script:Row | Add-Member -NotePropertyName 'anthropicAccessEntities' -NotePropertyValue @([PSCustomObject]@{ entityId = 'G1'; entityType = 'Group' }, [PSCustomObject]@{ entityId = 'g2'; entityType = 'Group' }) -Force
        }

        It 'aligns when exactly the named groups are selected' {
            (Invoke-Standard @{ anthropicAccess = 'selectedGroups'; anthropicAccessGroups = 'Sales, IT' }).Compliant | Should -BeTrue
        }

        It 'drifts and writes the named groups when the selection differs: <Case>' -ForEach @(
            @{ Case = 'a group missing'; Entities = @([PSCustomObject]@{ entityId = 'g1'; entityType = 'Group' }) }
            @{ Case = 'an extra user'; Entities = @([PSCustomObject]@{ entityId = 'g1'; entityType = 'Group' }, [PSCustomObject]@{ entityId = 'g2'; entityType = 'Group' }, [PSCustomObject]@{ entityId = 'u1'; entityType = 'User' }) }
        ) {
            $script:Row.anthropicAccessEntities = $Entities
            (Invoke-Standard @{ anthropicAccess = 'selectedGroups'; anthropicAccessGroups = 'Sales, IT' }).Compliant | Should -BeFalse
            $null = Invoke-Standard @{ anthropicAccess = 'selectedGroups'; anthropicAccessGroups = 'Sales, IT' } -Mode 'run'
            Should -Invoke Set-CIPPCopilotAIProvider -Times 1 -Exactly -ParameterFilter { $Access.anthropicAccess -eq 'selectedGroups' -and ($Groups.anthropicAccess.id -join ',') -eq 'g1,g2' }
        }

        It 'drifts from all users' {
            $script:Row.anthropicAccess = 'allUsers'
            (Invoke-Standard @{ anthropicAccess = 'selectedGroups'; anthropicAccessGroups = 'Sales' }).Compliant | Should -BeFalse
        }

        It 'reports no data and changes nothing when a named group is missing' {
            $Item = @{ Variables = [PSCustomObject]@{ anthropicAccess = 'selectedGroups'; anthropicAccessGroups = 'Sales, Finance' } }
            (Get-CIPPBaselineCopilotAIProvidersState -Item $Item -TenantFilter $script:Tenant).NoDataReason | Should -BeLike '*Finance*'
            $null = Invoke-Standard @{ anthropicAccess = 'selectedGroups'; anthropicAccessGroups = 'Sales, Finance' } -Mode 'run'
            Should -Invoke Set-CIPPCopilotAIProvider -Times 0 -Exactly
        }

        It 'refuses specific groups with no group names' {
            $Item = @{ Variables = [PSCustomObject]@{ anthropicAccess = 'selectedGroups' } }
            $State = Get-CIPPBaselineCopilotAIProvidersState -Item $Item -TenantFilter $script:Tenant
            $State.ConfigError | Should -BeTrue
        }
    }

    It 'grades flex routing <State> as compliant=<Compliant> when it must not be allowed' -ForEach @(
        @{ State = 'blocked'; Compliant = $true }, @{ State = 'notApplicable'; Compliant = $true }
        @{ State = 'allowed'; Compliant = $false }, @{ State = 'unreadable'; Compliant = $false }
    ) {
        $script:Row.flexRouting = $State
        (Invoke-Standard @{ flexRouting = @{ label = 'Not allowed'; value = 'blocked' } } -Standard 'CopilotFlexRouting').Compliant | Should -Be $Compliant
    }

    It 'remediates flex routing on its own' {
        $null = Invoke-Standard @{ flexRouting = @{ label = 'Not allowed'; value = 'blocked' } } -Mode 'run' -Standard 'CopilotFlexRouting'
        Should -Invoke Set-CIPPCopilotAIProvider -Times 1 -Exactly -ParameterFilter { $FlexRouting -eq 'blocked' -and -not $Access.Count }
    }
}
