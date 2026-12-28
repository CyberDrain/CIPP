# The stored copy the baseline grades: one row per tenant, and a failed read replaces it.

BeforeAll {
    . (Join-Path (Split-Path -Parent (Split-Path -Parent $PSCommandPath)) 'Fixtures/DefenderWebFiltering/Portal.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPDB/Public/DBCache/Set-CIPPDBCacheDefenderWebFiltering.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPCore/Public/Get-CIPPDBCacheSchedule.ps1')
    $script:Tenant = 'contoso.onmicrosoft.com'
}

Describe 'Set-CIPPDBCacheDefenderWebFiltering' {
    BeforeEach {
        Reset-FakePortal
        Mock Invoke-CIPPRestMethod { Invoke-FakePortal -Uri $Uri -Method $Method -Body $Body }
        Mock New-CIPPDbRequest { Get-FakeRow $TenantFilter }
        Mock Add-CIPPDbItem { Set-FakeRow $TenantFilter $InputObject[0] }
        Mock Test-Connection { $true }
        Mock Get-CIPPTenantCapabilities { [pscustomobject]@{ MDE_SMB = $true } }
        Mock Write-LogMessage {}
    }

    It 'asks nothing and stores no row for a tenant without a Defender for Endpoint plan' {
        Mock Get-CIPPTenantCapabilities { [pscustomobject]@{ EXCHANGE_S_STANDARD = $true } }
        Mock Add-CIPPDbItem {}

        Set-CIPPDBCacheDefenderWebFiltering -TenantFilter $script:Tenant

        Should -Invoke Invoke-CIPPRestMethod -Times 0 -Exactly
        Should -Invoke Write-LogMessage -Times 0 -Exactly
        Should -Invoke Add-CIPPDbItem -Times 1 -Exactly -ParameterFilter { $ClearOnEmpty -and @($InputObject).Count -eq 0 }
    }

    It 'stores the policies, the host that answered and status ok' {
        Add-FakePolicy list_all28

        Set-CIPPDBCacheDefenderWebFiltering -TenantFilter $script:Tenant

        $Row = Get-FakeRow $script:Tenant
        $Row.status | Should -Be 'ok'
        $Row.portalHost | Should -Be 'mde-rsp-apiportal-prd-eus3.securitycenter.windows.com'
        $Row.policies | Should -HaveCount 1
        $Row.policies[0].PolicyName | Should -Be 'CIPPDef all28'
        $Row.id | Should -Be 'DefenderWebFiltering'
        Should -Invoke Add-CIPPDbItem -Times 1 -Exactly -ParameterFilter { $Type -eq 'DefenderWebFiltering' -and $AddCount -and @($InputObject).Count -eq 1 }
    }

    It 'stores whether <Plan> allows one policy only' -ForEach @(
        @{ Plan = 'MDE_SMB'; One = $true }
        @{ Plan = 'WINDEFATP'; One = $false }
        @{ Plan = 'MDE_LITE'; One = $false }
    ) {
        Mock Get-CIPPTenantCapabilities { [pscustomobject]@{ $Plan = $true } }

        Set-CIPPDBCacheDefenderWebFiltering -TenantFilter $script:Tenant

        (Get-FakeRow $script:Tenant).defenderForBusiness | Should -Be $One
    }

    It 'stores unavailable, and keeps no old policy, when the licences cannot be read' {
        Add-FakePolicy list_all28
        Set-CIPPDBCacheDefenderWebFiltering -TenantFilter $script:Tenant
        Mock Get-CIPPTenantCapabilities { throw 'subscribedSkus failed' }

        Set-CIPPDBCacheDefenderWebFiltering -TenantFilter $script:Tenant

        $Row = Get-FakeRow $script:Tenant
        $Row.status | Should -Be 'unavailable'
        $Row.error | Should -BeLike '*subscribedSkus failed*'
        @($Row.policies) | Should -HaveCount 0
    }

    It 'stores an empty list for a tenant with no policy' {
        Set-CIPPDBCacheDefenderWebFiltering -TenantFilter $script:Tenant

        $Row = Get-FakeRow $script:Tenant
        $Row.status | Should -Be 'ok'
        @($Row.policies) | Should -HaveCount 0
    }

    It 'replaces the old policies with unavailable, the reason and the last host after a failed read' {
        Add-FakePolicy list_all28
        Set-CIPPDBCacheDefenderWebFiltering -TenantFilter $script:Tenant
        $script:Portal.Hosts = @()

        Set-CIPPDBCacheDefenderWebFiltering -TenantFilter $script:Tenant

        $Row = Get-FakeRow $script:Tenant
        $Row.status | Should -Be 'unavailable'
        $Row.error | Should -BeLike "*did not return this tenant's policies*"
        $Row.portalHost | Should -Be 'mde-rsp-apiportal-prd-eus3.securitycenter.windows.com'
        @($Row.policies) | Should -HaveCount 0
    }

    It 'logs one warning, never an error, on a server that cannot reach the hosts' {
        Mock Test-Connection { $false }

        { Set-CIPPDBCacheDefenderWebFiltering -TenantFilter $script:Tenant } | Should -Not -Throw

        (Get-FakeRow $script:Tenant).error | Should -Be "This CIPP server cannot reach Microsoft's Defender servers."
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Warning' }
        Should -Invoke Write-LogMessage -Times 0 -Exactly -ParameterFilter { $sev -eq 'Error' }
    }

    It 'is not collected nightly and is listed in both cache type registries' {
        $Schedule = Get-CIPPDBCacheSchedule
        foreach ($Name in $Schedule.Keys) {
            $Name | Should -Not -Be 'DefenderWebFiltering'
            $Schedule[$Name].Types | Should -Not -Contain 'DefenderWebFiltering'
        }
        foreach ($Path in 'Config/CIPPDBCacheTypes.json', '../frontend/src/data/CIPPDBCacheTypes.json') {
            $Types = Get-Content (Join-Path $script:RepoRoot $Path) -Raw | ConvertFrom-Json
            @($Types.Where({ $_.type -eq 'DefenderWebFiltering' })) | Should -HaveCount 1
        }
    }
}
