# CIS 2.4.2 passed on an enabled Strict preset rule alone, whoever it was scoped to.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    function Get-CIPPTestData { [CmdletBinding()] param($TenantFilter, $Type) }
    function Get-CIPPDbItem { [CmdletBinding()] param($TenantFilter, $Type, [switch]$CountsOnly) }
    function Get-CIPPTenantCapabilities { [CmdletBinding()] param($TenantFilter) }
    function Test-CIPPStandardLicense { [CmdletBinding()] param($StandardName, $TenantFilter, $Preset, [switch]$SkipLog) }
    function Add-CippTestResult { [CmdletBinding()] param($TenantFilter, $TestId, $TestType, $Status, $ResultMarkdown, $Risk, $Name, $UserImpact, $ImplementationEffort, $Category) }
    function Get-CippException { [CmdletBinding()] param($Exception) @{ NormalizedError = $Exception.Exception.Message } }

    . (Join-Path $RepoRoot 'Modules/CIPPTests/Public/Tests/CIS/Identity/Invoke-CippTestCIS_2_4_2.ps1')
}

Describe 'Invoke-CippTestCIS_2_4_2' {
    BeforeEach {
        Mock Add-CippTestResult { }
        Mock Get-CIPPTenantCapabilities { [PSCustomObject]@{ ATP_ENTERPRISE = $true } }
        Mock Get-CIPPTestData { $script:Rules }
    }

    It 'passes when the rules are scoped by <Property> alone' -ForEach @(
        @{ Property = 'SentTo' }
        @{ Property = 'SentToMemberOf' }
    ) {
        $script:Rules = foreach ($RuleType in 'EOP', 'ATP') {
            [PSCustomObject]@{ Identity = 'Strict Preset Security Policy'; RuleType = $RuleType; State = 'Enabled'; $Property = @('ceo@contoso.com') }
        }

        Invoke-CippTestCIS_2_4_2 -Tenant 'contoso.onmicrosoft.com'

        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Passed' }
    }

    It 'fails and names <Expected> when <Case>' -ForEach @(
        @{ Case = 'the ATP rule has no users or groups'; Expected = '*ATP Strict preset rule has no users or groups*'; Eop = @{ State = 'Enabled'; SentTo = @('ceo@contoso.com') }; Atp = @{ State = 'Enabled'; SentTo = @() } }
        @{ Case = 'the EOP rule is disabled'; Expected = '*EOP Strict preset rule is not enabled*'; Eop = @{ State = 'Disabled'; SentTo = @('ceo@contoso.com') }; Atp = @{ State = 'Enabled'; SentToMemberOf = @('vip@contoso.com') } }
        @{ Case = 'a licensed tenant has no ATP rule'; Expected = '*ATP Strict preset rule does not exist*'; Eop = @{ State = 'Enabled'; SentTo = @('ceo@contoso.com') }; Atp = $null }
    ) {
        $script:Rules = @(
            [PSCustomObject](@{ Identity = 'Strict Preset Security Policy'; RuleType = 'EOP' } + $Eop)
            if ($Atp) { [PSCustomObject](@{ Identity = 'Strict Preset Security Policy'; RuleType = 'ATP' } + $Atp) }
            [PSCustomObject]@{ Identity = 'Standard Preset Security Policy'; RuleType = 'ATP'; State = 'Enabled'; SentTo = @('all@contoso.com') }
        )

        Invoke-CippTestCIS_2_4_2 -Tenant 'contoso.onmicrosoft.com'

        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Failed' -and $ResultMarkdown -like $Expected }
    }
}
