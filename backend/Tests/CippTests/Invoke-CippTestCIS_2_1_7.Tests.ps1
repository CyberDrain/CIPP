# CIS 2.1.7 passed without targeted user and organisation domain protection.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    function Get-CIPPTestData { [CmdletBinding()] param($TenantFilter, $Type) }
    function Test-CIPPStandardLicense { [CmdletBinding()] param($StandardName, $TenantFilter, $Preset, [switch]$SkipLog) }
    function Add-CippTestResult { [CmdletBinding()] param($TenantFilter, $TestId, $TestType, $Status, $ResultMarkdown, $Risk, $Name, $UserImpact, $ImplementationEffort, $Category) }
    function Get-CippException { [CmdletBinding()] param($Exception) @{ NormalizedError = $Exception.Exception.Message } }

    . (Join-Path $RepoRoot 'Modules/CIPPTests/Public/Tests/CIS/Identity/Invoke-CippTestCIS_2_1_7.ps1')
    $script:Tenant = 'contoso.onmicrosoft.com'
}

Describe 'Invoke-CippTestCIS_2_1_7' {
    BeforeEach {
        $script:Data = @{}
        Mock Add-CippTestResult { }
        Mock Get-CIPPTestData { $script:Data[$Type] }
        Mock Test-CIPPStandardLicense { $true }
        $script:Policy = [PSCustomObject]@{
            Name = 'Office365 AntiPhish Default'; Enabled = $true; PhishThresholdLevel = 2
            EnableTargetedUserProtection = $true; EnableOrganizationDomainsProtection = $true
            EnableMailboxIntelligence = $true; EnableMailboxIntelligenceProtection = $true; EnableSpoofIntelligence = $true
            EnableFirstContactSafetyTips = $true; EnableSimilarUsersSafetyTips = $true; EnableSimilarDomainsSafetyTips = $true; EnableUnusualCharactersSafetyTips = $true
            TargetedUserProtectionAction = 'Quarantine'; MailboxIntelligenceProtectionAction = 'MoveToJmf'; TargetedDomainProtectionAction = 'Quarantine'; AuthenticationFailAction = 'Quarantine'
        }
        $script:Data['ExoAntiPhishPolicies'] = $script:Policy
    }

    It 'passes when every audited setting is in place' {
        Invoke-CippTestCIS_2_1_7 -Tenant $script:Tenant

        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Passed' }
    }

    It 'fails and names <_> when it is off' -ForEach @('EnableTargetedUserProtection', 'EnableOrganizationDomainsProtection') {
        $script:Policy.$_ = $false

        Invoke-CippTestCIS_2_1_7 -Tenant $script:Tenant

        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Failed' -and $ResultMarkdown -like "*| Office365 AntiPhish Default | $_ |*" }
    }

    It 'passes on a custom policy that is active through its rule' {
        $script:Policy.Enabled = $null
        $script:Data['ExoAntiPhishRules'] = [PSCustomObject]@{ AntiPhishPolicy = 'Office365 AntiPhish Default'; State = 'Enabled' }

        Invoke-CippTestCIS_2_1_7 -Tenant $script:Tenant

        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Passed' }
    }

    It 'fails when no policy is enabled' {
        $script:Policy.Enabled = $false

        Invoke-CippTestCIS_2_1_7 -Tenant $script:Tenant

        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Failed' -and $ResultMarkdown -eq 'No anti-phishing policy is enabled.' }
    }
}
