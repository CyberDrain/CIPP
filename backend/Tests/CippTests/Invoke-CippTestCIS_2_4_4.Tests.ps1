# CIS 2.4.4 was a manual stub.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    function Get-CIPPTestData { [CmdletBinding()] param($TenantFilter, $Type) }
    function Get-CIPPDbItem { [CmdletBinding()] param($TenantFilter, $Type, [switch]$CountsOnly) }
    function Get-CIPPTenantCapabilities { [CmdletBinding()] param($TenantFilter) }
    function Test-CIPPStandardLicense { [CmdletBinding()] param($StandardName, $TenantFilter, $Preset, [switch]$SkipLog) }
    function Add-CippTestResult { [CmdletBinding()] param($TenantFilter, $TestId, $TestType, $Status, $ResultMarkdown, $Risk, $Name, $UserImpact, $ImplementationEffort, $Category) }
    function Get-CippException { [CmdletBinding()] param($Exception) @{ NormalizedError = $Exception.Exception.Message } }

    . (Join-Path $RepoRoot 'Modules/CIPPTests/Public/Tests/CIS/Identity/Invoke-CippTestCIS_2_4_4.ps1')
    $script:Tenant = 'contoso.onmicrosoft.com'
}

Describe 'Invoke-CippTestCIS_2_4_4' {
    BeforeEach {
        $script:Data = @{}
        Mock Add-CippTestResult { }
        Mock Get-CIPPTestData { $script:Data[$Type] }
        $script:Counts = @{}
        Mock Get-CIPPDbItem { $script:Counts[$Type] }
        Mock Test-CIPPStandardLicense { $true }
        $script:Data['ExoTeamsProtectionPolicy'] = [PSCustomObject]@{ Name = 'Default Teams Protection Policy'; ZapEnabled = $true }
        $script:Counts['ExoTeamsProtectionPolicyRule'] = [PSCustomObject]@{ DataCount = 0 }
    }

    It 'passes when ZAP is on and the tenant has no rule' {
        Invoke-CippTestCIS_2_4_4 -Tenant $script:Tenant

        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Passed' }
    }

    It 'fails when ZAP is off' {
        $script:Data['ExoTeamsProtectionPolicy'].ZapEnabled = $false

        Invoke-CippTestCIS_2_4_4 -Tenant $script:Tenant

        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Failed' -and $ResultMarkdown -like '*ZapEnabled is off*' }
    }

    It 'fails when a rule excludes <Property>' -ForEach @(
        @{ Property = 'ExceptIfSentTo' }
        @{ Property = 'ExceptIfSentToMemberOf' }
        @{ Property = 'ExceptIfRecipientDomainIs' }
    ) {
        $script:Data['ExoTeamsProtectionPolicyRule'] = [PSCustomObject]@{ Name = 'Teams Protection Policy Rule'; $Property = @('excluded') }

        Invoke-CippTestCIS_2_4_4 -Tenant $script:Tenant

        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Failed' -and $ResultMarkdown -like "*'Teams Protection Policy Rule' excludes*" }
    }

    It 'passes when the rule has no exclusion' {
        $script:Data['ExoTeamsProtectionPolicyRule'] = [PSCustomObject]@{ Name = 'Teams Protection Policy Rule'; ExceptIfSentTo = @(); ExceptIfSentToMemberOf = $null }

        Invoke-CippTestCIS_2_4_4 -Tenant $script:Tenant

        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Passed' }
    }

    It 'is skipped when the <Case> was never collected' -ForEach @(
        @{ Case = 'policy'; Type = 'ExoTeamsProtectionPolicy' }
        @{ Case = 'rule'; Type = 'ExoTeamsProtectionPolicyRule' }
    ) {
        $script:Data.Remove($Type)
        $script:Counts.Remove($Type)

        Invoke-CippTestCIS_2_4_4 -Tenant $script:Tenant

        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Skipped' -and $ResultMarkdown -like "$Type cache not found*" }
    }

    It 'is unlicensed without Defender for Office 365' {
        Mock Test-CIPPStandardLicense { $false }

        Invoke-CippTestCIS_2_4_4 -Tenant $script:Tenant

        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Unlicensed' }
    }

    It 'reports a failed licence lookup instead of unlicensed' {
        Mock Get-CIPPTenantCapabilities { throw 'Capabilities unavailable' }
        Mock Test-CIPPStandardLicense { $false }

        Invoke-CippTestCIS_2_4_4 -Tenant $script:Tenant

        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Failed' -and $ResultMarkdown -like '*Capabilities unavailable*' }
    }
}
