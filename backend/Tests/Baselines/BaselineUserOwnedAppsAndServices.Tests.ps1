# UserOwnedAppsAndServices is a single-file definition: the REAL definition runs through the REAL
# engine and the REAL GraphRequest executor against mocked AppsAndServices cache rows and a
# mocked New-GraphPostRequest. The thin collector is tested against a mocked Graph read.

BeforeAll {
    $script:RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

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
    function New-GraphGetRequest { param($uri, $tenantid, $NoPagination) }
    function New-GraphPostRequest { param($tenantid, $uri, $type, $body, $AsApp) }
    function Add-CIPPDbItem { param($TenantFilter, $Type, $Data, [switch]$AddCount, [switch]$ClearOnEmpty) }

    . (Join-Path $script:RepoRoot 'Modules/CIPPCore/Public/Get-CIPPIntuneCompareExclusions.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPCore/Public/Compare-CIPPIntuneObject.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public/Helpers/Get-CIPPBaselineCommand.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public/Helpers/Expand-CIPPBaselineToken.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public/Helpers/Invoke-CIPPBaselineStandard.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public/Executors/Invoke-CIPPBaselineGraphRequest.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPDB/Public/DBCache/Set-CIPPDBCacheAppsAndServices.ps1')

    $script:Tenant = 'contoso.onmicrosoft.com'
    $script:Definition = Get-Content (Join-Path $script:RepoRoot 'Config/BaselineStandards/Global Standards/UserOwnedAppsAndServices.json') -Raw | ConvertFrom-Json

    function New-EngineItem {
        param($Variables)
        @{
            TenantFilter = $script:Tenant; Standard = 'UserOwnedAppsAndServices'; BaseName = 'UserOwnedAppsAndServices'
            Variables = $Variables; Tiers = @(); AlertEnabled = $false; RemediateEnabled = $true
        }
    }
    function New-CachedSettings {
        param([bool]$Store = $true, [bool]$Trials = $true)
        [PSCustomObject]@{ isOfficeStoreEnabled = $Store; isAppAndServicesTrialEnabled = $Trials } | ConvertTo-Json | ConvertFrom-Json
    }
}

Describe 'Set-CIPPDBCacheAppsAndServices' {
    BeforeEach {
        Mock Write-LogMessage {}
        Mock Add-CIPPDbItem {}
    }

    It 'caches the settings object, the same row shape the Settings collector writes' {
        Mock New-GraphGetRequest { [PSCustomObject]@{ settings = [PSCustomObject]@{ isOfficeStoreEnabled = $true; isAppAndServicesTrialEnabled = $false } } }
        Set-CIPPDBCacheAppsAndServices -TenantFilter $script:Tenant
        Should -Invoke New-GraphGetRequest -Times 1 -Exactly -ParameterFilter { $uri -eq 'https://graph.microsoft.com/beta/admin/appsAndServices' -and $tenantid -eq $script:Tenant }
        Should -Invoke Add-CIPPDbItem -Times 1 -Exactly -ParameterFilter {
            $Type -eq 'AppsAndServices' -and $AddCount -and @($Data).Count -eq 1 -and
            $Data[0].isOfficeStoreEnabled -eq $true -and $Data[0].isAppAndServicesTrialEnabled -eq $false -and
            $null -eq $Data[0].PSObject.Properties['settings']
        }
    }

    It 'writes nothing and logs when <Case>, so the last good row stays' -ForEach @(
        @{ Case = 'the read fails'; Response = { throw 'Forbidden' } }
        @{ Case = 'Graph returns null settings'; Response = { [PSCustomObject]@{ settings = $null } } }
    ) {
        Mock New-GraphGetRequest $Response
        Set-CIPPDBCacheAppsAndServices -TenantFilter $script:Tenant
        Should -Invoke Add-CIPPDbItem -Times 0 -Exactly
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $Sev -eq 'Error' }
    }
}

Describe 'UserOwnedAppsAndServices definition' {
    BeforeEach {
        Mock Get-CIPPBaselineDefinition { $script:Definition }
        Mock Get-CIPPAzDataTableEntity { @() }
        Mock Set-CIPPBaselineResult { }
        Mock Add-CIPPBaselineHistoryEvent { }
        Mock Send-CIPPBaselineAlert { }
        Mock Write-LogMessage { }
        Mock New-GraphPostRequest { }
        Mock Get-CIPPTenantCapabilities { [PSCustomObject]@{} }
    }

    It 'links the CIS 1.3.4 test and reads the AppsAndServices cache' {
        $script:Definition.appliesToTest | Should -Be @('CIS_1_3_4')
        $script:Definition.tag | Should -Contain 'CIS M365 7.0.0 (1.3.4)'
        $script:Definition.read.cacheType | Should -Be 'AppsAndServices'
    }

    Context 'grading' {
        It 'expects the Office Store and trials off when no switch is configured' {
            Mock New-CIPPDbRequest { New-CachedSettings }
            $Result = Invoke-CIPPBaselineStandard -Item (New-EngineItem ([PSCustomObject]@{})) -Mode 'compare'
            $Result.Compliant | Should -BeFalse
            $Result.ExpectedValue.isOfficeStoreEnabled | Should -BeExactly $false
            $Result.ExpectedValue.isAppAndServicesTrialEnabled | Should -BeExactly $false
            @($Result.Diff).Property | Sort-Object | Should -Be @('isAppAndServicesTrialEnabled', 'isOfficeStoreEnabled')
        }

        It 'is compliant when both are already off' {
            Mock New-CIPPDbRequest { New-CachedSettings -Store $false -Trials $false }
            (Invoke-CIPPBaselineStandard -Item (New-EngineItem ([PSCustomObject]@{})) -Mode 'compare').Compliant | Should -BeTrue
        }

        It 'maps the <Switch> switch to its own property and to no other' -ForEach @(
            @{ Switch = 'isOfficeStoreEnabled' }
            @{ Switch = 'isAppAndServicesTrialEnabled' }
        ) {
            Mock New-CIPPDbRequest { New-CachedSettings -Store $false -Trials $false }
            $Result = Invoke-CIPPBaselineStandard -Item (New-EngineItem ([PSCustomObject]@{ $Switch = $true })) -Mode 'compare'
            $Result.ExpectedValue.$Switch | Should -BeExactly $true
            @($Result.Diff).Property | Should -Be @($Switch)
        }

        It 'reports No Data when the AppsAndServices cache is empty' {
            Mock New-CIPPDbRequest { @() }
            $Result = Invoke-CIPPBaselineStandard -Item (New-EngineItem ([PSCustomObject]@{})) -Mode 'compare'
            $Result.Status | Should -Be 'No Data'
            $Result.Outcome | Should -Be 'Skipped-NoCache'
        }
    }

    Context 'remediation' {
        It 'PATCHes both settings as Booleans under settings, delegated' {
            Mock New-CIPPDbRequest { New-CachedSettings }
            $Result = Invoke-CIPPBaselineStandard -Item (New-EngineItem ([PSCustomObject]@{ isOfficeStoreEnabled = $false; isAppAndServicesTrialEnabled = $true })) -Mode 'run'
            $Result.Remediated | Should -BeTrue
            Should -Invoke New-GraphPostRequest -Times 1 -Exactly -ParameterFilter {
                $tenantid -eq $script:Tenant -and $type -eq 'PATCH' -and $AsApp -eq $false -and
                $uri -eq 'https://graph.microsoft.com/beta/admin/appsAndServices' -and
                $body -ceq '{"settings":{"isOfficeStoreEnabled":false,"isAppAndServicesTrialEnabled":true}}'
            }
        }

        It 'does not write when the tenant already complies' {
            Mock New-CIPPDbRequest { New-CachedSettings -Store $false -Trials $false }
            $null = Invoke-CIPPBaselineStandard -Item (New-EngineItem ([PSCustomObject]@{})) -Mode 'run'
            Should -Invoke New-GraphPostRequest -Times 0 -Exactly
        }
    }
}
