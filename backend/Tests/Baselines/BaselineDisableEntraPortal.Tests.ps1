# DisableEntraPortal is a single-file definition: the REAL definition runs through the REAL engine and the
# REAL GraphRequest executor against a mocked EntraUxSettings cache row and a mocked New-GraphPostRequest.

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
    function Set-CIPPDBCacheEntraUxSettings { param($TenantFilter) }
    function New-GraphPostRequest { param($tenantid, $uri, $type, $body, $AsApp) }

    . (Join-Path $script:RepoRoot 'Modules/CIPPCore/Public/Get-CIPPIntuneCompareExclusions.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPCore/Public/Compare-CIPPIntuneObject.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public/Helpers/Get-CIPPBaselineCommand.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public/Helpers/Expand-CIPPBaselineToken.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public/Helpers/Invoke-CIPPBaselineStandard.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public/Executors/Invoke-CIPPBaselineGraphRequest.ps1')

    $script:Tenant = 'contoso.onmicrosoft.com'
    $script:Definition = Get-Content (Join-Path $script:RepoRoot 'Config/BaselineStandards/Entra (AAD) Standards/DisableEntraPortal.json') -Raw | ConvertFrom-Json

    function New-EngineItem {
        param($Variables)
        @{
            TenantFilter = $script:Tenant; Standard = 'DisableEntraPortal'; BaseName = 'DisableEntraPortal'
            Variables = $Variables; Tiers = @(); AlertEnabled = $false; RemediateEnabled = $true
        }
    }
    function New-CachedSettings {
        param([bool]$Restrict = $false)
        [PSCustomObject]@{ id = 'uxSetting'; restrictNonAdminAccess = $Restrict } | ConvertTo-Json | ConvertFrom-Json
    }
}

Describe 'DisableEntraPortal definition' {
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

    It 'expects access to be restricted by default and flags an open tenant' {
        Mock New-CIPPDbRequest { New-CachedSettings -Restrict $false }
        $Result = Invoke-CIPPBaselineStandard -Item (New-EngineItem ([PSCustomObject]@{})) -Mode 'compare'
        $Result.Compliant | Should -BeFalse
        $Result.ExpectedValue.restrictNonAdminAccess | Should -BeExactly $true
        @($Result.Diff).Property | Should -Be @('restrictNonAdminAccess')
    }

    It 'is compliant when access is already restricted' {
        Mock New-CIPPDbRequest { New-CachedSettings -Restrict $true }
        (Invoke-CIPPBaselineStandard -Item (New-EngineItem ([PSCustomObject]@{})) -Mode 'compare').Compliant | Should -BeTrue
    }

    It 'honours the switch being turned off' {
        Mock New-CIPPDbRequest { New-CachedSettings -Restrict $true }
        $Result = Invoke-CIPPBaselineStandard -Item (New-EngineItem ([PSCustomObject]@{ restrictNonAdminAccess = $false })) -Mode 'compare'
        $Result.Compliant | Should -BeFalse
        $Result.ExpectedValue.restrictNonAdminAccess | Should -BeExactly $false
    }

    It 'reports No Data rather than drift when the cache is empty' {
        Mock New-CIPPDbRequest { @() }
        $Result = Invoke-CIPPBaselineStandard -Item (New-EngineItem ([PSCustomObject]@{})) -Mode 'compare'
        $Result.Compliant | Should -BeFalse
        $Result.Status | Should -Be 'No Data'
    }

    It 'PATCHes uxSetting with a boolean' {
        Mock New-CIPPDbRequest { New-CachedSettings -Restrict $false }
        $Result = Invoke-CIPPBaselineStandard -Item (New-EngineItem ([PSCustomObject]@{})) -Mode 'run'
        $Result.Remediated | Should -BeTrue
        Should -Invoke New-GraphPostRequest -Times 1 -Exactly -ParameterFilter {
            $Sent = $body | ConvertFrom-Json
            $tenantid -eq $script:Tenant -and $type -eq 'PATCH' -and
            $uri -ceq 'https://graph.microsoft.com/beta/admin/entra/uxSetting' -and
            @($Sent.PSObject.Properties).Count -eq 1 -and $Sent.restrictNonAdminAccess -is [bool] -and $Sent.restrictNonAdminAccess -eq $true
        }
    }

    It 'does not write when compliant or in compare mode' {
        Mock New-CIPPDbRequest { New-CachedSettings -Restrict $true }
        $null = Invoke-CIPPBaselineStandard -Item (New-EngineItem ([PSCustomObject]@{})) -Mode 'run'
        Mock New-CIPPDbRequest { New-CachedSettings -Restrict $false }
        $null = Invoke-CIPPBaselineStandard -Item (New-EngineItem ([PSCustomObject]@{})) -Mode 'compare'
        Should -Invoke New-GraphPostRequest -Times 0 -Exactly
    }

    It 'registers the EntraUxSettings cache type for the backend, the frontend and the Graph schedule' {
        foreach ($Path in 'Config/CIPPDBCacheTypes.json', '../frontend/src/data/CIPPDBCacheTypes.json') {
            $Types = Get-Content (Join-Path $script:RepoRoot $Path) -Raw | ConvertFrom-Json
            @($Types.Where({ $_.type -eq 'EntraUxSettings' })).Count | Should -Be 1
        }
        Get-Content (Join-Path $script:RepoRoot 'Modules/CIPPCore/Public/Get-CIPPDBCacheSchedule.ps1') -Raw | Should -Match "'EntraUxSettings'"
        Get-Content (Join-Path $script:RepoRoot '../frontend/src/utils/cippdb-cache-categories.js') -Raw | Should -Match '"EntraUxSettings"'
    }
}
