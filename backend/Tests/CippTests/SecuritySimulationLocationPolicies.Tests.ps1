BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
    . (Join-Path $RepoRoot 'Modules/CIPPTests/Public/Helpers/Invoke-CippSecuritySimulationTest.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/SecuritySimulations/Get-CIPPCAWhatIfVerdict.ps1')
    $script:Scenarios = @([System.IO.File]::ReadAllText((Join-Path $RepoRoot 'Modules/CIPPTests/Public/Tests/SecuritySimulations/scenarios.json')) | ConvertFrom-Json -Depth 20)

    function Test-CIPPStandardLicense { $true }
    function Add-CippTestResult { param($Status, $ResultDataJson) [PSCustomObject]@{ Status = $Status; Data = $ResultDataJson | ConvertFrom-Json -Depth 20 } }
    function Get-CippSecuritySimulationContext { $script:Context }

    $script:Country = 'c0000000-0000-0000-0000-000000000001'
    function Get-Policy([string]$Name, [string]$State, $Locations) {
        [PSCustomObject]@{
            displayName   = $Name
            state         = $State
            policyApplies = $true
            conditions    = [PSCustomObject]@{ locations = $Locations }
            grantControls = [PSCustomObject]@{ operator = 'OR'; builtInControls = @('block') }
        }
    }
    $script:CountryBlock = Get-Policy 'Block outside allowed countries' 'enabled' ([PSCustomObject]@{ includeLocations = @('All'); excludeLocations = @($Country) })

    function Invoke-Scenario([string]$ScenarioId, $Policies) {
        $script:Context = @{
            Tenant             = 't.com'
            Scenarios          = $Scenarios
            Plans              = @{ $ScenarioId = [PSCustomObject]@{ Licensed = $true; CALicensed = $true; Persona = 'user'; Identity = [PSCustomObject]@{ userId = 'u1' } } }
            WhatIf             = @{ "$ScenarioId|SignIn" = [PSCustomObject]@{ Policies = @($Policies); Error = $null } }
            Standards          = @{}
            Rules              = @()
            CountryLocationIds = @($Country)
        }
        Invoke-CippSecuritySimulationTest -Tenant 't.com' -ScenarioId $ScenarioId
    }
}

Describe 'Security Simulations with a country block' {
    It 'does not prevent device-code phishing and lists the missing device code block' {
        $Result = Invoke-Scenario 'DeviceCodePhishing' @($CountryBlock, (Get-Policy 'Block device code flow' 'enabledForReportingButNotEnforced' $null))
        $Result.Status | Should -Be 'Failed'
        $Result.Data.summary.prevented | Should -BeFalse
        $SignIn = $Result.Data.steps.Where({ $_.id -eq 'SignIn' })[0]
        $SignIn.verdict | Should -Be 'allowed'
        $SignIn.whatIf.reportOnlyWouldStop | Should -Be @('Block device code flow')
        $Result.Data.summary.fixes.name | Should -Contain 'Block device code flow sign-ins'
    }

    It 'prevents device-code phishing when device code flow is blocked' {
        $Result = Invoke-Scenario 'DeviceCodePhishing' @($CountryBlock, (Get-Policy 'Block device code flow' 'enabled' $null))
        $Result.Data.summary.prevented | Should -BeTrue
        $Result.Data.summary.preventedAtStep | Should -Be 'SignIn'
    }

    It 'treats a country block as counted when no country locations are cached' {
        $null = Invoke-Scenario 'DeviceCodePhishing' @($CountryBlock)
        $script:Context.CountryLocationIds = @()
        $Result = Invoke-CippSecuritySimulationTest -Tenant 't.com' -ScenarioId 'DeviceCodePhishing'
        $Result.Data.summary.prevented | Should -BeTrue
    }

    It 'still prevents the sign-in from outside allowed countries' {
        $Result = Invoke-Scenario 'SignInOutsideAllowedCountries' @($CountryBlock)
        $Result.Data.summary.prevented | Should -BeTrue
        $Result.Data.steps.Where({ $_.id -eq 'SignIn' })[0].whatIf.blockedBy | Should -Be @('Block outside allowed countries')
    }
}

Describe 'Get-CippSecuritySimulationContext country locations' {
    BeforeAll {
        Add-Type -Path (Join-Path $RepoRoot 'Shared/CIPPSharp/bin/CIPPSharp.dll') -ErrorAction SilentlyContinue
        . (Join-Path $RepoRoot 'Modules/CIPPTests/Public/Helpers/Get-CippSecuritySimulationContext.ps1')
        $script:Root = Join-Path ([IO.Path]::GetTempPath()) ('secsim-' + [guid]::NewGuid().ToString('N'))
        $ScenarioDir = Join-Path $script:Root 'Modules/CIPPTests/Public/Tests/SecuritySimulations'
        $null = New-Item -ItemType Directory -Path $ScenarioDir -Force
        Set-Content -Path (Join-Path $ScenarioDir 'scenarios.json') -Value '[{"id":"S1","steps":[{"id":"SignIn","whatIf":{"clientAppType":"browser"}}]}]'
        $script:OldRoot = $env:CIPPRootPath
        $env:CIPPRootPath = $script:Root

        function Get-CippTable { @{} }
        function Get-CIPPAzDataTableEntity { @() }
        function ConvertTo-CIPPODataFilterValue { param($Value) $Value }
        function Resolve-CIPPSimulationIdentity { [PSCustomObject]@{ userId = 'u1' } }
        function New-CIPPCAWhatIfRequest { @{} }
        function Invoke-CIPPCAWhatIf { [PSCustomObject]@{ Policies = @(); Error = $null } }
        function Get-CIPPSimulationCache {
            param($TenantFilter, $Type, $Fields)
            if ($Type -eq 'NamedLocations') {
                [PSCustomObject]@{ id = 'country-1'; '@odata.type' = '#microsoft.graph.countryNamedLocation' }
                [PSCustomObject]@{ id = 'ip-1'; '@odata.type' = '#microsoft.graph.ipNamedLocation' }
            }
        }
    }

    AfterAll {
        $env:CIPPRootPath = $script:OldRoot
        Remove-Item -Path $script:Root -Recurse -Force -ErrorAction SilentlyContinue
    }

    It 'keeps only country named location ids' {
        $script:CippSecuritySimulationContext = $null
        (Get-CippSecuritySimulationContext -Tenant 't.com').CountryLocationIds | Should -Be @('country-1')
    }
}
