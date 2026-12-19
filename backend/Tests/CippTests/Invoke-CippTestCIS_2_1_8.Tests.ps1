# CIS 2.1.8 passed on any SPF record, whatever its all term.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    function Get-CIPPDomainAnalyser { [CmdletBinding()] param($TenantFilter) }
    function Add-CippTestResult { [CmdletBinding()] param($TenantFilter, $TestId, $TestType, $Status, $ResultMarkdown, $Risk, $Name, $UserImpact, $ImplementationEffort, $Category) }
    function Get-CippException { [CmdletBinding()] param($Exception) @{ NormalizedError = $Exception.Exception.Message } }

    . (Join-Path $RepoRoot 'Modules/CIPPTests/Public/Tests/CIS/Identity/Invoke-CippTestCIS_2_1_8.ps1')
    $script:Tenant = 'contoso.onmicrosoft.com'
}

Describe 'Invoke-CippTestCIS_2_1_8' {
    BeforeEach {
        Mock Add-CippTestResult { }
    }

    It 'is <Expected> for the record <Record>' -ForEach @(
        @{ Record = 'v=spf1 include:spf.protection.outlook.com -all'; Expected = 'Passed' }
        @{ Record = 'v=spf1 include:spf.protection.outlook.com ~all'; Expected = 'Passed' }
        @{ Record = 'v=spf1 include:spf.protection.outlook.com ?all'; Expected = 'Failed' }
        @{ Record = 'v=spf1 include:spf.protection.outlook.com +all'; Expected = 'Failed' }
        @{ Record = 'v=spf1 include:spf.protection.outlook.com'; Expected = 'Failed' }
        @{ Record = 'v=spf1 -all +all'; Expected = 'Failed' }
        @{ Record = 'v=spf1 -all ip4:192.0.2.1'; Expected = 'Failed' }
        @{ Record = 'v=spf1 -all '; Expected = 'Passed' }
        @{ Record = ''; Expected = 'Failed' }
    ) {
        Mock Get-CIPPDomainAnalyser { [PSCustomObject]@{ Domain = 'contoso.com'; ActualSPFRecord = $Record } }

        Invoke-CippTestCIS_2_1_8 -Tenant $script:Tenant

        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq $Expected }
    }
}
