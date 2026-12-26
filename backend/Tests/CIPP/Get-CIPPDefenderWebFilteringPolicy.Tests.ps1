# The reader of the Defender web content filtering policies: which host it asks, in which order, and what counts
# as an answer.

BeforeAll {
    . (Join-Path (Split-Path -Parent (Split-Path -Parent $PSCommandPath)) 'Fixtures/DefenderWebFiltering/Portal.ps1')

    function Get-Prefix ($HostName) { $HostName -replace '^mde-rsp-apiportal-prd-([a-z0-9]+)\..*', '$1' }
    function Get-Asked { @($script:Portal.Requests.Where({ $_.Path -like '*webcategory*' }) | ForEach-Object { Get-Prefix $_.Host }) }
}

Describe 'Get-CIPPDefenderWebFilteringPolicy' {
    BeforeEach {
        Reset-FakePortal
        Mock Invoke-CIPPRestMethod { Invoke-FakePortal -Uri $Uri -Method $Method -Body $Body }
        Mock New-CIPPDbRequest { Get-FakeRow $TenantFilter }
        Mock Test-Connection { $true }
    }

    It 'gives an empty list, not nothing, for a tenant with no policy' {
        $Read = Get-CIPPDefenderWebFilteringPolicy -TenantFilter 'contoso.com'

        $Read.policies | Should -HaveCount 0
        , $Read.policies | Should -BeOfType [object[]]
        $Read.portalHost | Should -Be 'mde-rsp-apiportal-prd-eus3.securitycenter.windows.com'
    }

    It 'gives a list of one for one policy and of two for two' {
        Add-FakePolicy list_all28
        @((Get-CIPPDefenderWebFilteringPolicy -TenantFilter 'contoso.com').policies) | Should -HaveCount 1

        Reset-FakePortal
        Add-FakePolicy list_two
        $Read = Get-CIPPDefenderWebFilteringPolicy -TenantFilter 'contoso.com'
        $Read.policies.PolicyName | Should -Be @('CIPPDef helper 1', 'CIPPDef helper 2')
    }

    It 'asks with the delegated token of the Defender portal scope' {
        Mock Get-GraphToken { @{ Authorization = 'Bearer test' } }

        $null = Get-CIPPDefenderWebFilteringPolicy -TenantFilter 'contoso.com'

        Should -Invoke Get-GraphToken -ParameterFilter { $scope -eq 'https://api.securitycenter.windows.com/.default' -and -not $AsApp }
    }

    It 'asks the hosts of <Country> first and stops at the first that answers' -ForEach @(
        @{ Country = 'GB'; Region = 'ukw'; Order = @('uks', 'ukw') }
        @{ Country = 'DE'; Region = 'weu3'; Order = @('weu', 'weu3') }
    ) {
        $script:Portal.Hosts = @("mde-rsp-apiportal-prd-$Region.securitycenter.windows.com")
        $script:Portal.Country = $Country

        $null = Get-CIPPDefenderWebFilteringPolicy -TenantFilter 'contoso.com'

        Get-Asked | Should -Be $Order
    }

    It 'asks the stored host first and needs no country lookup when it answers' {
        $script:Portal.Hosts = @('mde-rsp-apiportal-prd-eus3.securitycenter.windows.com', 'mde-rsp-apiportal-prd-cus3.securitycenter.windows.com')
        Set-FakeRow 'contoso.com' ([pscustomobject]@{ status = 'ok'; portalHost = 'mde-rsp-apiportal-prd-cus3.securitycenter.windows.com'; policies = @() })

        $null = Get-CIPPDefenderWebFilteringPolicy -TenantFilter 'contoso.com'

        Get-Asked | Should -Be @('cus3')
        @($script:Portal.Requests.Where({ $_.Host -eq 'graph.microsoft.com' })) | Should -HaveCount 0
    }

    It 'falls back to the other hosts, without the stored one, when it no longer answers' {
        Set-FakeRow 'contoso.com' ([pscustomobject]@{ status = 'ok'; portalHost = 'mde-rsp-apiportal-prd-weu.securitycenter.windows.com'; policies = @() })

        $Read = Get-CIPPDefenderWebFilteringPolicy -TenantFilter 'contoso.com'

        $Read.portalHost | Should -BeLike '*-prd-eus3.*'
        Get-Asked | Should -Be @('weu', 'eus', 'eus3')
    }

    It 'does not ask a host that accepts no connection, after waiting 3 seconds for it' {
        Mock Test-Connection { $TargetName -like '*-prd-eus3.*' }

        $null = Get-CIPPDefenderWebFilteringPolicy -TenantFilter 'contoso.com'

        Get-Asked | Should -Be @('eus3')
        Should -Invoke Test-Connection -ParameterFilter { $TcpPort -eq 443 -and $TimeoutSeconds -eq 3 }
    }

    It 'says this server cannot reach the Defender servers when none accepts a connection' {
        Mock Test-Connection { $false }

        { Get-CIPPDefenderWebFilteringPolicy -TenantFilter 'contoso.com' } | Should -Throw "This CIPP server cannot reach Microsoft's Defender servers."
        Get-Asked | Should -HaveCount 0
    }

    It 'says Microsoft did not return the policies, with the last answer, when hosts answer but none with the list' {
        $script:Portal.Hosts = @()

        { Get-CIPPDefenderWebFilteringPolicy -TenantFilter 'contoso.com' } | Should -Throw "Microsoft's Defender servers did not return this tenant's policies. If Defender was never set up on this tenant, open Assets > Devices in its Defender portal once and try again a day later. The last answer was: Response status code does not indicate success: 500"
        Get-Asked | Should -HaveCount 18
    }

    It 'does not take a page of text for the policy list' {
        $script:Portal.Page = '<!DOCTYPE html><html><body>Sign in</body></html>'

        { Get-CIPPDefenderWebFilteringPolicy -TenantFilter 'contoso.com' } | Should -Throw "*did not return this tenant's policies. If Defender was never set up*"
        # The text did not count as an answer, so the search went on
        Get-Asked | Should -HaveCount 18
    }
}
