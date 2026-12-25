# Safe Documents needs SAFEDOCS and priority account protection needs Defender for Office 365 Plan 2. Business
# Premium has Plan 1 and neither, so these tests must not grade it on them.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    function Get-CIPPTenantCapabilities { [CmdletBinding()] param($TenantFilter) }
    function Get-CIPPTestData { [CmdletBinding()] param($TenantFilter, $Type) }
    function Get-CIPPDbItem { [CmdletBinding()] param($TenantFilter, $Type, [switch]$CountsOnly) }
    function Add-CippTestResult { [CmdletBinding()] param($TenantFilter, $TestId, $TestType, $Status, $ResultMarkdown, $Risk, $Name, $UserImpact, $ImplementationEffort, $Category) }
    function Write-LogMessage { [CmdletBinding()] param($API, $tenant, $message, $sev, $LogData) }
    function Get-CippException { [CmdletBinding()] param($Exception) @{ NormalizedError = $Exception.Exception.Message } }

    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Functions/Test-CIPPStandardLicense.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPTests/Public/Tests/CIS/Identity/Invoke-CippTestCIS_2_1_5.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPTests/Public/Tests/CIS/Identity/Invoke-CippTestCIS_2_4_1.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPTests/Public/Tests/ORCA/Identity/Invoke-CippTestORCA225.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPTests/Public/Tests/ORCA/Identity/Invoke-CippTestORCA234.ps1')

    function Set-TenantPlans {
        param([string[]]$Plans)
        $script:Capabilities = [PSCustomObject]@{}
        foreach ($Plan in $Plans) { $script:Capabilities | Add-Member -NotePropertyName $Plan -NotePropertyValue $true }
    }
}

Describe 'Safe Documents and priority account licensing' {
    BeforeEach {
        Mock Add-CippTestResult { $script:Status = $Status; $script:Markdown = $ResultMarkdown }
        Mock Get-CIPPTenantCapabilities { $script:Capabilities }
        Mock Get-CIPPTestData { $script:Atp }
        $script:Atp = [PSCustomObject]@{ EnableATPForSPOTeamsODB = $true; EnableSafeDocs = $false; AllowSafeDocsOpen = $true }
    }

    It 'CIS_2_1_5 does not require the Safe Documents values without SAFEDOCS' {
        Set-TenantPlans 'ATP_ENTERPRISE'

        Invoke-CippTestCIS_2_1_5 -Tenant 'contoso.com'

        $script:Status | Should -Be 'Passed'
    }

    It 'CIS_2_1_5 still requires Defender for SharePoint, OneDrive and Teams without SAFEDOCS' {
        Set-TenantPlans 'ATP_ENTERPRISE'
        $script:Atp.EnableATPForSPOTeamsODB = $false

        Invoke-CippTestCIS_2_1_5 -Tenant 'contoso.com'

        $script:Status | Should -Be 'Failed'
        $script:Markdown | Should -BeLike '*EnableATPForSPOTeamsODB*'
        $script:Markdown | Should -Not -BeLike '*SafeDocs*'
    }

    It 'CIS_2_1_5 requires all three values with SAFEDOCS' {
        Set-TenantPlans 'ATP_ENTERPRISE', 'SAFEDOCS'

        Invoke-CippTestCIS_2_1_5 -Tenant 'contoso.com'

        $script:Markdown | Should -BeLike '*EnableSafeDocs*'
        $script:Markdown | Should -BeLike '*AllowSafeDocsOpen*'
    }

    It 'ORCA225 is <Expected> with <Plan>' -ForEach @(
        @{ Plan = 'ATP_ENTERPRISE'; Expected = 'Unlicensed' }
        @{ Plan = 'SAFEDOCS'; Expected = 'Failed' }
    ) {
        Set-TenantPlans $Plan

        Invoke-CippTestORCA225 -Tenant 'contoso.com'

        $script:Status | Should -Be $Expected
    }

    It 'ORCA225 reports a failed licence lookup instead of unlicensed' {
        Mock Get-CIPPTenantCapabilities { throw 'Capabilities unavailable' }

        Invoke-CippTestORCA225 -Tenant 'contoso.com'

        $script:Markdown | Should -BeLike '*Capabilities unavailable*'
    }

    It 'ORCA234 is <Expected> with <Plan>' -ForEach @(
        @{ Plan = 'ATP_ENTERPRISE'; Expected = 'Unlicensed' }
        @{ Plan = 'SAFEDOCS'; Expected = 'Failed' }
    ) {
        Set-TenantPlans $Plan

        Invoke-CippTestORCA234 -Tenant 'contoso.com'

        $script:Status | Should -Be $Expected
    }

    It 'CIS_2_4_1 is <Expected> with <Plan>' -ForEach @(
        @{ Plan = 'ATP_ENTERPRISE'; Expected = 'Unlicensed' }
        @{ Plan = 'THREAT_INTELLIGENCE'; Expected = 'Skipped' }
        @{ Plan = 'THREAT_INTELLIGENCE_GOV'; Expected = 'Skipped' }
    ) {
        Set-TenantPlans $Plan
        Mock Get-CIPPTestData { }

        Invoke-CippTestCIS_2_4_1 -Tenant 'contoso.com'

        $script:Status | Should -Be $Expected
    }
}
