BeforeAll {
    $script:RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    function New-CIPPDbRequest { param($TenantFilter, $Type, $Fields) }
    . (Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public/PrepareHooks/Get-CIPPBaselineEnableLitigationHoldState.ps1')

    $script:Mailboxes = @(
        [PSCustomObject]@{ UPN = 'none@contoso.com'; LicensedForLitigationHold = $true; LitigationHoldEnabled = $false; LitigationHoldDuration = 'Unlimited' }
        [PSCustomObject]@{ UPN = 'short@contoso.com'; LicensedForLitigationHold = $true; LitigationHoldEnabled = $true; LitigationHoldDuration = '30.00:00:00' }
        [PSCustomObject]@{ UPN = 'equal@contoso.com'; LicensedForLitigationHold = $true; LitigationHoldEnabled = $true; LitigationHoldDuration = '3650.00:00:00' }
        [PSCustomObject]@{ UPN = 'long@contoso.com'; LicensedForLitigationHold = $true; LitigationHoldEnabled = $true; LitigationHoldDuration = '7300.00:00:00' }
        [PSCustomObject]@{ UPN = 'forever@contoso.com'; LicensedForLitigationHold = $true; LitigationHoldEnabled = $true; LitigationHoldDuration = 'Unlimited' }
        [PSCustomObject]@{ UPN = 'unknown-status@contoso.com'; LicensedForLitigationHold = $true; LitigationHoldEnabled = $null; LitigationHoldDuration = '7300.00:00:00' }
        [PSCustomObject]@{ UPN = 'unknown-duration@contoso.com'; LicensedForLitigationHold = $true; LitigationHoldEnabled = $true; LitigationHoldDuration = $null }
        [PSCustomObject]@{ UPN = 'unlicensed@contoso.com'; LicensedForLitigationHold = $false; LitigationHoldEnabled = $true; LitigationHoldDuration = '30.00:00:00' }
    )
    function Invoke-Hook {
        param($Days)
        (Get-CIPPBaselineEnableLitigationHoldState -Item ([PSCustomObject]@{ Variables = [PSCustomObject]@{ days = $Days } }) -TenantFilter 'contoso.onmicrosoft.com').Current.offenders
    }
}

Describe 'Get-CIPPBaselineEnableLitigationHoldState' {
    BeforeEach {
        Mock New-CIPPDbRequest { $script:Mailboxes }
    }

    It 'keeps the previous hold-only verdict when no days are set' {
        @(Invoke-Hook '') | Should -Be @('none@contoso.com', 'unknown-status@contoso.com')
    }

    It 'flags a hold shorter than the set days and never a longer one' {
        @(Invoke-Hook '3650') | Should -Be @('none@contoso.com', 'short@contoso.com')
    }

    It 'flags every limited hold when the days are Unlimited' {
        @(Invoke-Hook 'Unlimited') | Should -Be @('equal@contoso.com', 'long@contoso.com', 'none@contoso.com', 'short@contoso.com')
    }
}
