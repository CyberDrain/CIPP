BeforeAll {
    $script:RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $script:Definition = Get-Content (Join-Path $script:RepoRoot 'Config/BaselineStandards/Teams Standards/TeamsGlobalCallingPolicy.json') -Raw | ConvertFrom-Json
    $script:Names = @('ExplicitRecordingConsent', 'AllowCloudRecordingForCalls', 'AllowTranscriptionForCalling', 'Copilot', 'CallRecordingExpirationDays', 'AllowCallForwardingToPhone', 'SpamFilteringEnabledType', 'BusyOnBusyEnabledType', 'AllowVoicemail', 'AllowWebPSTNCalling')

    function Write-LogMessage { param($API, $tenant, $message, $Sev, $LogData) }
    function Set-CippBaselineRunContext { param($RunId) }
    function Update-CippQueueEntry { param($RowKey, $Status, $Name) }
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
    function Set-CIPPDBCacheCsTeamsCallingPolicy { param($TenantFilter) }
    function New-TeamsRequestV2 { param($TenantFilter, $Type, $Action, $Identity, $Parameters, [switch]$NoRead) }

    . (Join-Path $script:RepoRoot 'Modules/CIPPCore/Public/Get-CIPPIntuneCompareExclusions.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPCore/Public/Compare-CIPPIntuneObject.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public/Helpers/Get-CIPPBaselineCommand.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public/Helpers/Expand-CIPPBaselineToken.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public/Helpers/Invoke-CIPPBaselineStandard.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public/Executors/Invoke-CIPPBaselineTeamsRequest.ps1')

    $script:Tenant = 'contoso.onmicrosoft.com'
    function New-EngineItem {
        param([hashtable]$Variables = @{})
        @{
            TenantFilter = $script:Tenant; Standard = 'TeamsGlobalCallingPolicy'; BaseName = 'TeamsGlobalCallingPolicy'
            Variables = [PSCustomObject]$Variables; Tiers = @(); AlertEnabled = $false; RemediateEnabled = $true
        }
    }
    # Microsoft's defaults for the Global calling policy, as the cache collector stores them.
    function New-CachedPolicy {
        [PSCustomObject]@{
            Identity                     = 'Global'
            ExplicitRecordingConsent     = 'Disabled'
            AllowCloudRecordingForCalls  = $true
            AllowTranscriptionForCalling = $true
            Copilot                      = 'Enabled'
            CallRecordingExpirationDays  = 60
            AllowCallForwardingToPhone   = $true
            SpamFilteringEnabledType     = 'Enabled'
            BusyOnBusyEnabledType        = 'Disabled'
            AllowVoicemail               = 'UserOverride'
            MusicOnHoldEnabledType       = 'Enabled'
        } | ConvertTo-Json | ConvertFrom-Json
    }
}

Describe 'TeamsGlobalCallingPolicy definition' {
    It 'manages exactly the ten calling policy settings' {
        $script:Definition.variables.PSObject.Properties.Name | Should -Be $script:Names
        $script:Definition.expected.PSObject.Properties.Name | Should -Be $script:Names
        $script:Definition.remediate.cmdlets[0].params.PSObject.Properties.Name | Should -Be $script:Names
    }

    It 'declares every variable optional so a blank one keeps the tenant value' {
        foreach ($Name in $script:Names) {
            $Variable = $script:Definition.variables.$Name
            $Variable.omitWhenBlank | Should -BeTrue
            $Variable.PSObject.Properties.Name | Should -Not -Contain 'required'
            $Variable.PSObject.Properties.Name | Should -Not -Contain 'recommended'
            $script:Definition.expected.$Name | Should -Be "%$Name%"
            $script:Definition.remediate.cmdlets[0].params.$Name | Should -Be "%$Name%"
        }
    }

    It 'offers exactly the documented values for each picker' {
        $Values = @{
            ExplicitRecordingConsent     = @('', 'Enabled', 'Disabled')
            AllowCloudRecordingForCalls  = @('', $true, $false)
            AllowTranscriptionForCalling = @('', $true, $false)
            Copilot                      = @('', 'Enabled', 'EnabledWithTranscript', 'Disabled')
            AllowCallForwardingToPhone   = @('', $true, $false)
            SpamFilteringEnabledType     = @('', 'Enabled', 'Disabled')
            BusyOnBusyEnabledType        = @('', 'Enabled', 'Unanswered', 'UserOverride', 'Disabled')
            AllowVoicemail               = @('', 'AlwaysEnabled', 'AlwaysDisabled', 'UserOverride')
            AllowWebPSTNCalling          = @('', $true, $false)
        }
        foreach ($Name in $Values.Keys) {
            $script:Definition.variables.$Name.default | Should -Be ''
            @($script:Definition.variables.$Name.options.value) | Should -Be $Values[$Name]
        }
        $script:Definition.variables.CallRecordingExpirationDays.type | Should -Be 'number'
    }

    It 'reads the cached calling policy through a collector that exists and writes through the Teams executor' {
        $script:Definition.read.cacheType | Should -Be 'CsTeamsCallingPolicy'
        Join-Path $script:RepoRoot 'Modules/CIPPDB/Public/DBCache/Set-CIPPDBCacheCsTeamsCallingPolicy.ps1' | Should -Exist
        (Get-Content (Join-Path $script:RepoRoot 'Modules/CIPPCore/Public/Get-CIPPDBCacheSchedule.ps1') -Raw) | Should -Match "'CsTeamsCallingPolicy'"
        foreach ($Registry in 'Config/CIPPDBCacheTypes.json', '../frontend/src/data/CIPPDBCacheTypes.json') {
            @((Get-Content (Join-Path $script:RepoRoot $Registry) -Raw | ConvertFrom-Json).type) | Should -Contain 'CsTeamsCallingPolicy' -Because $Registry
        }
        $script:Definition.remediate.executor | Should -Be 'TeamsRequest'
        $script:Definition.remediate.cmdlets[0].cmdlet | Should -Be 'Set-CsTeamsCallingPolicy'
        $script:Definition.remediate.cmdlets[0].PSObject.Properties.Name | Should -Not -Contain 'identity'
    }
}

Describe 'TeamsGlobalCallingPolicy through the engine' {
    BeforeEach {
        Mock Get-CIPPBaselineDefinition { $script:Definition }
        Mock Get-CIPPAzDataTableEntity { @() }
        Mock Set-CIPPBaselineResult { }
        Mock Add-CIPPBaselineHistoryEvent { }
        Mock Send-CIPPBaselineAlert { }
        Mock Write-LogMessage { }
        Mock New-TeamsRequestV2 { }
        Mock Get-CIPPTenantCapabilities { [PSCustomObject]@{ TEAMS1 = $true } }
        Mock New-CIPPDbRequest { New-CachedPolicy }
    }

    Context 'grading' {
        It 'is compliant and expects nothing when every setting is left blank' {
            $Result = Invoke-CIPPBaselineStandard -Item (New-EngineItem) -Mode 'compare'
            $Result.Compliant | Should -BeTrue
            @($Result.ExpectedValue.PSObject.Properties).Count | Should -Be 0
        }

        It 'is compliant when every configured value matches, with the days saved as text by the form' {
            $Result = Invoke-CIPPBaselineStandard -Mode 'compare' -Item (New-EngineItem @{
                    ExplicitRecordingConsent = 'Disabled'; AllowCloudRecordingForCalls = $true; AllowTranscriptionForCalling = $true
                    Copilot = 'Enabled'; CallRecordingExpirationDays = '60'; AllowCallForwardingToPhone = $true
                    SpamFilteringEnabledType = 'Enabled'; BusyOnBusyEnabledType = 'Disabled'; AllowVoicemail = 'UserOverride'
                })
            $Result.Compliant | Should -BeTrue
            @($Result.Diff).Count | Should -Be 0
        }

        It 'drifts on <Name> alone when only that setting differs' -ForEach @(
            @{ Name = 'ExplicitRecordingConsent'; Value = 'Enabled' }
            @{ Name = 'AllowCloudRecordingForCalls'; Value = $false }
            @{ Name = 'AllowTranscriptionForCalling'; Value = $false }
            @{ Name = 'Copilot'; Value = 'EnabledWithTranscript' }
            @{ Name = 'CallRecordingExpirationDays'; Value = '30' }
            @{ Name = 'AllowCallForwardingToPhone'; Value = $false }
            @{ Name = 'SpamFilteringEnabledType'; Value = 'Disabled' }
            @{ Name = 'BusyOnBusyEnabledType'; Value = 'Enabled' }
            @{ Name = 'AllowVoicemail'; Value = 'AlwaysDisabled' }
        ) {
            $Result = Invoke-CIPPBaselineStandard -Item (New-EngineItem @{ $Name = $Value }) -Mode 'compare'
            $Result.Compliant | Should -BeFalse
            @($Result.Diff).Property | Should -Be @($Name)
            $Result.ExpectedValue.PSObject.Properties.Name | Should -Be @($Name)
        }

        It 'unwraps the option objects the picker saves' {
            $Result = Invoke-CIPPBaselineStandard -Mode 'compare' -Item (New-EngineItem @{
                    ExplicitRecordingConsent   = [PSCustomObject]@{ label = 'Off'; value = 'Disabled' }
                    AllowCallForwardingToPhone = [PSCustomObject]@{ label = 'Off'; value = $false }
                })
            @($Result.Diff).Property | Should -Be @('AllowCallForwardingToPhone')
            $Result.ExpectedValue.AllowCallForwardingToPhone | Should -BeExactly $false
        }

        It 'reports no data rather than drift when the calling policy cache is empty' {
            Mock New-CIPPDbRequest { @() }
            $Result = Invoke-CIPPBaselineStandard -Item (New-EngineItem @{ ExplicitRecordingConsent = 'Enabled' }) -Mode 'compare'
            $Result.Compliant | Should -BeFalse
            $Result.Outcome | Should -Be 'Skipped-NoCache'
        }
    }

    Context 'remediation' {
        It 'writes only the configured settings to the Global calling policy, typed' {
            $Result = Invoke-CIPPBaselineStandard -Mode 'run' -Item (New-EngineItem @{
                    ExplicitRecordingConsent = 'Enabled'; AllowCallForwardingToPhone = $false; CallRecordingExpirationDays = '30'
                })
            $Result.Remediated | Should -BeTrue
            Should -Invoke New-TeamsRequestV2 -Times 1 -Exactly
            Should -Invoke New-TeamsRequestV2 -Times 1 -Exactly -ParameterFilter {
                $TenantFilter -eq $script:Tenant -and $Type -eq 'Set-CsTeamsCallingPolicy' -and $Action -eq 'Set' -and $Identity -eq 'Global' -and
                @($Parameters.Keys).Count -eq 3 -and
                $Parameters['ExplicitRecordingConsent'] -ceq 'Enabled' -and
                $Parameters['AllowCallForwardingToPhone'] -is [bool] -and $Parameters['AllowCallForwardingToPhone'] -eq $false -and
                $Parameters['CallRecordingExpirationDays'] -isnot [string] -and $Parameters['CallRecordingExpirationDays'] -eq 30
            }
        }

        It 'does not write when the tenant already complies or nothing is configured' {
            $null = Invoke-CIPPBaselineStandard -Item (New-EngineItem @{ SpamFilteringEnabledType = 'Enabled' }) -Mode 'run'
            $null = Invoke-CIPPBaselineStandard -Item (New-EngineItem) -Mode 'run'
            Should -Invoke New-TeamsRequestV2 -Times 0 -Exactly
        }
    }
}
