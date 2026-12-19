# IntuneRemoteHelp is a single-file definition: the REAL definition runs through the REAL
# engine and the REAL GraphRequest executor against a mocked IntuneRemoteAssistanceSettings
# cache row and a mocked New-GraphPostRequest.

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
    function Set-CIPPDBCacheIntuneRemoteAssistanceSettings { param($TenantFilter) }
    function New-GraphPostRequest { param($tenantid, $uri, $type, $body, $AsApp) }

    . (Join-Path $script:RepoRoot 'Modules/CIPPCore/Public/Get-CIPPIntuneCompareExclusions.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPCore/Public/Compare-CIPPIntuneObject.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public/Helpers/Get-CIPPBaselineCommand.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public/Helpers/Expand-CIPPBaselineToken.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public/Helpers/Invoke-CIPPBaselineStandard.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public/Executors/Invoke-CIPPBaselineGraphRequest.ps1')

    $script:Tenant = 'contoso.onmicrosoft.com'
    $script:Definition = Get-Content (Join-Path $script:RepoRoot 'Config/BaselineStandards/Intune Standards/IntuneRemoteHelp.json') -Raw | ConvertFrom-Json

    function New-EngineItem {
        param($Variables)
        @{
            TenantFilter = $script:Tenant; Standard = 'IntuneRemoteHelp'; BaseName = 'IntuneRemoteHelp'
            Variables = $Variables; Tiers = @(); AlertEnabled = $false; RemediateEnabled = $true
        }
    }
    function New-CachedSettings {
        param([string]$State = 'disabled', [bool]$Unenrolled = $false, [bool]$BlockChat = $false)
        [PSCustomObject]@{
            id                               = 'remoteAssistanceSettings'
            remoteAssistanceState            = $State
            allowSessionsToUnenrolledDevices = $Unenrolled
            blockChat                        = $BlockChat
        } | ConvertTo-Json | ConvertFrom-Json
    }
}

Describe 'IntuneRemoteHelp definition' {
    BeforeEach {
        Mock Get-CIPPBaselineDefinition { $script:Definition }
        Mock Get-CIPPAzDataTableEntity { @() }
        Mock Set-CIPPBaselineResult { }
        Mock Add-CIPPBaselineHistoryEvent { }
        Mock Send-CIPPBaselineAlert { }
        Mock Write-LogMessage { }
        Mock New-GraphPostRequest { }
        Mock Get-CIPPTenantCapabilities { [PSCustomObject]@{ INTUNE_A = $true; REMOTE_HELP = $true } }
    }

    Context 'grading' {
        It 'expects Remote Help enabled with both toggles on when nothing is configured' {
            Mock New-CIPPDbRequest { New-CachedSettings }
            $Result = Invoke-CIPPBaselineStandard -Item (New-EngineItem ([PSCustomObject]@{})) -Mode 'compare'
            $Result.Compliant | Should -BeFalse
            $Result.ExpectedValue.remoteAssistanceState | Should -BeExactly 'enabled'
            $Result.ExpectedValue.allowSessionsToUnenrolledDevices | Should -BeExactly $true
            $Result.ExpectedValue.blockChat | Should -BeExactly $true
            @($Result.Diff).Property | Sort-Object | Should -Be @('allowSessionsToUnenrolledDevices', 'blockChat', 'remoteAssistanceState')
        }

        It 'is compliant when the tenant already matches the defaults' {
            Mock New-CIPPDbRequest { New-CachedSettings -State 'enabled' -Unenrolled $true -BlockChat $true }
            (Invoke-CIPPBaselineStandard -Item (New-EngineItem ([PSCustomObject]@{})) -Mode 'compare').Compliant | Should -BeTrue
        }

        It 'maps the <Variable> variable to its own property and to no other' -ForEach @(
            @{ Variable = 'remoteAssistanceState'; Value = [PSCustomObject]@{ label = 'Disabled'; value = 'disabled' }; Expected = 'disabled' }
            @{ Variable = 'allowSessionsToUnenrolledDevices'; Value = $false; Expected = $false }
            @{ Variable = 'blockChat'; Value = $false; Expected = $false }
        ) {
            # Tenant matches the defaults; changing one variable must drift on exactly that one.
            Mock New-CIPPDbRequest { New-CachedSettings -State 'enabled' -Unenrolled $true -BlockChat $true }
            $Result = Invoke-CIPPBaselineStandard -Item (New-EngineItem ([PSCustomObject]@{ $Variable = $Value })) -Mode 'compare'
            $Result.ExpectedValue.$Variable | Should -BeExactly $Expected
            @($Result.Diff).Property | Should -Be @($Variable)
        }

        It 'reports No Data rather than drift when the cache is empty' {
            Mock New-CIPPDbRequest { @() }
            $Result = Invoke-CIPPBaselineStandard -Item (New-EngineItem ([PSCustomObject]@{})) -Mode 'compare'
            $Result.Compliant | Should -BeFalse
            $Result.Outcome | Should -Be 'Skipped-NoCache'
            $Result.Status | Should -Be 'No Data'
        }
    }

    Context 'licensing' {
        It 'skips a tenant that has <Case>' -ForEach @(
            @{ Case = 'Intune but no Remote Help'; Plans = @{ INTUNE_A = $true } }
            @{ Case = 'Remote Help but no Intune'; Plans = @{ REMOTE_HELP = $true } }
        ) {
            Mock Get-CIPPTenantCapabilities { [PSCustomObject]$Plans }
            Mock New-CIPPDbRequest { New-CachedSettings }
            $Result = Invoke-CIPPBaselineStandard -Item (New-EngineItem ([PSCustomObject]@{})) -Mode 'run'
            $Result.Outcome | Should -Be 'Skipped-License'
            Should -Invoke New-CIPPDbRequest -Times 0 -Exactly
            Should -Invoke New-GraphPostRequest -Times 0 -Exactly
        }
    }

    Context 'remediation' {
        It 'PATCHes all three settings with their own values and types' {
            Mock New-CIPPDbRequest { New-CachedSettings }
            $Variables = [PSCustomObject]@{
                remoteAssistanceState            = [PSCustomObject]@{ label = 'Enabled'; value = 'enabled' }
                allowSessionsToUnenrolledDevices = $false
                blockChat                        = $true
            }
            $Result = Invoke-CIPPBaselineStandard -Item (New-EngineItem $Variables) -Mode 'run'
            $Result.Remediated | Should -BeTrue
            Should -Invoke New-GraphPostRequest -Times 1 -Exactly -ParameterFilter {
                $Sent = $body | ConvertFrom-Json
                $tenantid -eq $script:Tenant -and $type -eq 'PATCH' -and $AsApp -eq $true -and
                $uri -ceq 'https://graph.microsoft.com/beta/deviceManagement/remoteAssistanceSettings' -and
                @($Sent.PSObject.Properties).Count -eq 3 -and
                $Sent.remoteAssistanceState -ceq 'enabled' -and
                $Sent.allowSessionsToUnenrolledDevices -is [bool] -and $Sent.allowSessionsToUnenrolledDevices -eq $false -and
                $Sent.blockChat -is [bool] -and $Sent.blockChat -eq $true
            }
        }

        It 'can turn Remote Help off' {
            Mock New-CIPPDbRequest { New-CachedSettings -State 'enabled' -Unenrolled $true -BlockChat $true }
            $null = Invoke-CIPPBaselineStandard -Item (New-EngineItem ([PSCustomObject]@{ remoteAssistanceState = 'disabled' })) -Mode 'run'
            Should -Invoke New-GraphPostRequest -Times 1 -Exactly -ParameterFilter { ($body | ConvertFrom-Json).remoteAssistanceState -ceq 'disabled' }
        }

        It 'does not write when the tenant already complies' {
            Mock New-CIPPDbRequest { New-CachedSettings -State 'enabled' -Unenrolled $true -BlockChat $true }
            $null = Invoke-CIPPBaselineStandard -Item (New-EngineItem ([PSCustomObject]@{})) -Mode 'run'
            Should -Invoke New-GraphPostRequest -Times 0 -Exactly
        }

        It 'does not write in compare mode' {
            Mock New-CIPPDbRequest { New-CachedSettings }
            $null = Invoke-CIPPBaselineStandard -Item (New-EngineItem ([PSCustomObject]@{})) -Mode 'compare'
            Should -Invoke New-GraphPostRequest -Times 0 -Exactly
        }
    }
}
