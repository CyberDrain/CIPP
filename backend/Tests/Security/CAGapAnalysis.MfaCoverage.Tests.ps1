# Pester tests for Test-CIPPCAGapMfaCoverage.
#
# An all-users MFA policy for a single application counted as MFA for everyone and hid the Critical finding.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $CaFolder = Join-Path $RepoRoot 'Modules/CIPPCore/Public/SecuritySimulations/CAAnalysis'
    . (Join-Path $CaFolder 'New-CIPPCAGapFinding.ps1')
    . (Join-Path $CaFolder 'Test-CIPPCAGapMfaCoverage.ps1')

    function New-MfaPolicy {
        param([string[]]$Apps)
        [pscustomobject]@{
            displayName   = 'MFA for all users'
            conditions    = [pscustomobject]@{
                users        = [pscustomobject]@{ includeUsers = @('All') }
                applications = [pscustomobject]@{ includeApplications = $Apps }
            }
            grantControls = [pscustomobject]@{ builtInControls = @('mfa'); authenticationStrength = $null }
        }
    }
}

Describe 'Test-CIPPCAGapMfaCoverage' {
    It 'reports a Critical finding when the all-users MFA policy covers a single app' {
        $Finding = @(Test-CIPPCAGapMfaCoverage -Context @{ Enabled = @(New-MfaPolicy -Apps 'MicrosoftAdminPortals'); ReportOnly = @() })
        $Finding.severity | Should -Be 'Critical'
        $Finding.title | Should -Be 'No policy requires multifactor authentication from all users for all applications'
    }

    It 'reports nothing when the all-users MFA policy covers all apps' {
        Test-CIPPCAGapMfaCoverage -Context @{ Enabled = @(New-MfaPolicy -Apps 'All'); ReportOnly = @() } | Should -BeNullOrEmpty
    }
}
