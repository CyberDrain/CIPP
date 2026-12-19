# CIS 2.1.10 did not check pct=100 or the rua address.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    function Get-CIPPDomainAnalyser { [CmdletBinding()] param($TenantFilter) }
    function Add-CippTestResult { [CmdletBinding()] param($TenantFilter, $TestId, $TestType, $Status, $ResultMarkdown, $Risk, $Name, $UserImpact, $ImplementationEffort, $Category) }
    function Get-CippException { [CmdletBinding()] param($Exception) @{ NormalizedError = $Exception.Exception.Message } }

    . (Join-Path $RepoRoot 'Modules/CIPPTests/Public/Tests/CIS/Identity/Invoke-CippTestCIS_2_1_10.ps1')
    $script:Tenant = 'contoso.onmicrosoft.com'
}

Describe 'Invoke-CippTestCIS_2_1_10' {
    BeforeEach {
        Mock Add-CippTestResult { }
    }

    It 'is <Expected> with policy <Policy>, pct=100 <Percent> and rua <Reporting>' -ForEach @(
        @{ Policy = 'Reject'; Percent = $true; Reporting = $true; Expected = 'Passed' }
        @{ Policy = 'Quarantine'; Percent = $true; Reporting = $true; Expected = 'Passed' }
        @{ Policy = 'None'; Percent = $true; Reporting = $true; Expected = 'Failed' }
        @{ Policy = 'Reject'; Percent = $false; Reporting = $true; Expected = 'Failed' }
        @{ Policy = 'Reject'; Percent = $true; Reporting = $false; Expected = 'Failed' }
        @{ Policy = 'Reject'; Percent = ''; Reporting = ''; Expected = 'Failed' }
    ) {
        Mock Get-CIPPDomainAnalyser { [PSCustomObject]@{ Domain = 'contoso.com'; DMARCPresent = $true; DMARCActionPolicy = $Policy; DMARCPercentagePass = $Percent; DMARCReportingActive = $Reporting } }

        Invoke-CippTestCIS_2_1_10 -Tenant $script:Tenant

        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq $Expected }
    }
}
