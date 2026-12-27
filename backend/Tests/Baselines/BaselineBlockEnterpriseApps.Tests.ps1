# Get-CIPPBaselineBlockEnterpriseAppsState decides which listed apps the sweep disables or creates disabled.

BeforeAll {
    $script:RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    function Get-CIPPBaselineCacheRows { param($TenantFilter, $Type, $Fields) }
    function Test-CIPPBaselineCacheCollected { param($TenantFilter, $Type) }
    . (Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public/PrepareHooks/Get-CIPPBaselineBlockEnterpriseAppsState.ps1')

    $script:SavedAppId = $env:ApplicationID
    $env:ApplicationID = '99999999-9999-9999-9999-999999999999'
    $script:Tenant = 'contoso.onmicrosoft.com'
    $script:Enabled = '11111111-1111-1111-1111-111111111111'
    $script:Disabled = '22222222-2222-2222-2222-222222222222'
    $script:Missing = '33333333-3333-3333-3333-333333333333'
    function script:New-BlockItem { param($Apps) [PSCustomObject]@{ Variables = [PSCustomObject]@{ apps = $Apps } } }
}

AfterAll {
    $env:ApplicationID = $script:SavedAppId
}

Describe 'Get-CIPPBaselineBlockEnterpriseAppsState' {
    BeforeEach {
        Mock Test-CIPPBaselineCacheCollected { $true }
        Mock Get-CIPPBaselineCacheRows { @(
                [PSCustomObject]@{ appId = $script:Enabled; displayName = 'Rogue Mail Sync'; accountEnabled = $true },
                [PSCustomObject]@{ appId = $script:Disabled; displayName = 'Old Scanner'; accountEnabled = $false },
                [PSCustomObject]@{ appId = 'unlisted'; displayName = 'Unlisted'; accountEnabled = $true }
            ) }
    }

    It 'targets enabled and missing apps, skips disabled and unlisted ones' {
        $Item = New-BlockItem -Apps @(@{ label = 'Rogue'; value = $script:Enabled.ToUpperInvariant() }, $script:Disabled, $script:Missing)
        $Prepared = Get-CIPPBaselineBlockEnterpriseAppsState -Item $Item -TenantFilter $script:Tenant
        $Prepared.Current.offenders | Should -Be @("Rogue Mail Sync ($script:Enabled)", "$script:Missing (not in the tenant yet)")
        @($Prepared.Current.targets.appId) | Should -Be @($script:Enabled, $script:Missing)
    }

    It 'is in line once every listed app is disabled' {
        $Prepared = Get-CIPPBaselineBlockEnterpriseAppsState -Item (New-BlockItem -Apps @($script:Disabled)) -TenantFilter $script:Tenant
        @($Prepared.Current.offenders).Count | Should -Be 0
    }

    It 'refuses an entry that is not an app ID' {
        $Prepared = Get-CIPPBaselineBlockEnterpriseAppsState -Item (New-BlockItem -Apps @('Rogue Mail Sync')) -TenantFilter $script:Tenant
        $Prepared.Current | Should -BeNullOrEmpty
        $Prepared.ConfigError | Should -BeTrue
    }

    It 'refuses to block CIPP''s own app' {
        $Prepared = Get-CIPPBaselineBlockEnterpriseAppsState -Item (New-BlockItem -Apps @($script:Enabled, $env:ApplicationID)) -TenantFilter $script:Tenant
        $Prepared.Current | Should -BeNullOrEmpty
        $Prepared.NoDataReason | Should -BeLike "*CIPP's own app*"
    }

    It 'reads no data until the service principal cache has been collected' {
        Mock Get-CIPPBaselineCacheRows { @() }
        Mock Test-CIPPBaselineCacheCollected { $false }
        $Prepared = Get-CIPPBaselineBlockEnterpriseAppsState -Item (New-BlockItem -Apps @($script:Missing)) -TenantFilter $script:Tenant
        $Prepared.Current | Should -BeNullOrEmpty
        $Prepared.ConfigError | Should -BeNullOrEmpty
    }
}
