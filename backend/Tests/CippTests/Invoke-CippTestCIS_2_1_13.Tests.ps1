# CIS 2.1.13 was a manual stub.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    function Get-CIPPTestData { [CmdletBinding()] param($TenantFilter, $Type) }
    function Add-CippTestResult { [CmdletBinding()] param($TenantFilter, $TestId, $TestType, $Status, $ResultMarkdown, $Risk, $Name, $UserImpact, $ImplementationEffort, $Category) }
    function Get-CippException { [CmdletBinding()] param($Exception) @{ NormalizedError = $Exception.Exception.Message } }

    . (Join-Path $RepoRoot 'Modules/CIPPTests/Public/Tests/CIS/Identity/Invoke-CippTestCIS_2_1_13.ps1')
    $script:Tenant = 'contoso.onmicrosoft.com'
}

Describe 'Invoke-CippTestCIS_2_1_13' {
    BeforeEach {
        $script:Data = @{}
        Mock Add-CippTestResult { }
        Mock Get-CIPPTestData { $script:Data[$Type] }
    }

    It 'is <Expected> when the safe list is <SafeList>' -ForEach @(
        @{ SafeList = $false; Expected = 'Passed' }
        @{ SafeList = $true; Expected = 'Failed' }
    ) {
        $script:Data['ExoHostedConnectionFilterPolicy'] = [PSCustomObject]@{ Identity = 'Default'; IsDefault = $true; IPAllowList = @(); EnableSafeList = $SafeList }

        Invoke-CippTestCIS_2_1_13 -Tenant $script:Tenant

        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq $Expected }
    }

    It 'is skipped when the policy was never collected' {
        Invoke-CippTestCIS_2_1_13 -Tenant $script:Tenant

        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Skipped' }
    }
}
