# Pester tests for Invoke-CippTestCIS_5_1_2_1
#
# The test read PerUserMFAState, but Get-CIPPMFAState writes the per-user state as PerUser
# (lower-case 'enabled' / 'enforced' / 'disabled') and the UPN as UPN, so it passed on every tenant.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    function Get-CIPPTestData { [CmdletBinding()] param($TenantFilter, $Type) }
    function Add-CippTestResult { [CmdletBinding()] param($TenantFilter, $TestId, $TestType, $Status, $ResultMarkdown, $Risk, $Name, $UserImpact, $ImplementationEffort, $Category) }
    function Get-CippException { [CmdletBinding()] param($Exception) @{ NormalizedError = $Exception.Exception.Message } }

    . (Join-Path $RepoRoot 'Modules/CIPPTests/Public/Tests/CIS/Identity/Invoke-CippTestCIS_5_1_2_1.ps1')
    $script:Tenant = 'contoso.onmicrosoft.com'
}

Describe 'Invoke-CippTestCIS_5_1_2_1' {
    BeforeEach {
        Mock Add-CippTestResult { }
        Mock Get-CIPPTestData { $script:Rows } -ParameterFilter { $Type -eq 'MFAState' }
    }

    It 'fails and names users with per-user MFA enforced or enabled' {
        $script:Rows = @(
            [PSCustomObject]@{ UPN = 'a@contoso.com'; PerUser = 'enforced' }
            [PSCustomObject]@{ UPN = 'b@contoso.com'; PerUser = 'enabled' }
            [PSCustomObject]@{ UPN = 'c@contoso.com'; PerUser = 'disabled' }
        )

        Invoke-CippTestCIS_5_1_2_1 -Tenant $script:Tenant

        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter {
            $Status -eq 'Failed' -and $ResultMarkdown -like '2 user(s)*a@contoso.com (enforced)*b@contoso.com (enabled)*' -and $ResultMarkdown -notlike '*c@contoso.com*'
        }
    }

    It 'passes when every user has per-user MFA disabled' {
        $script:Rows = @([PSCustomObject]@{ UPN = 'c@contoso.com'; PerUser = 'disabled' })

        Invoke-CippTestCIS_5_1_2_1 -Tenant $script:Tenant

        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Passed' }
    }
}
