# CIS 2.1.12 was a manual stub.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    function Get-CIPPTestData { [CmdletBinding()] param($TenantFilter, $Type) }
    function Add-CippTestResult { [CmdletBinding()] param($TenantFilter, $TestId, $TestType, $Status, $ResultMarkdown, $Risk, $Name, $UserImpact, $ImplementationEffort, $Category) }
    function Get-CippException { [CmdletBinding()] param($Exception) @{ NormalizedError = $Exception.Exception.Message } }

    . (Join-Path $RepoRoot 'Modules/CIPPTests/Public/Tests/CIS/Identity/Invoke-CippTestCIS_2_1_12.ps1')
    $script:Tenant = 'contoso.onmicrosoft.com'
}

Describe 'Invoke-CippTestCIS_2_1_12' {
    BeforeEach {
        $script:Data = @{}
        Mock Add-CippTestResult { }
        Mock Get-CIPPTestData { $script:Data[$Type] }
    }

    It 'is <Expected> when the default policy allows <Case>' -ForEach @(
        @{ Case = 'no address'; AllowList = @(); Expected = 'Passed' }
        @{ Case = 'an address'; AllowList = @('203.0.113.7'); Expected = 'Failed' }
    ) {
        $script:Data['ExoHostedConnectionFilterPolicy'] = [PSCustomObject]@{ Identity = 'Default'; IsDefault = $true; IPAllowList = $AllowList; EnableSafeList = $false }

        Invoke-CippTestCIS_2_1_12 -Tenant $script:Tenant

        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq $Expected -and ($Expected -eq 'Passed' -or $ResultMarkdown -like '*203.0.113.7*') }
    }

    It 'is skipped when the policy was never collected' {
        Invoke-CippTestCIS_2_1_12 -Tenant $script:Tenant

        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Skipped' }
    }
}
