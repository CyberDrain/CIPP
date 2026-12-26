# Pester tests for Get-BreachInfo. The tenant lookup sends one request per domain and geoipdb answers a
# burst with intermittent 502s, so transient failures are retried. A lookup that keeps failing must still
# throw: the breach alert resolves anything a run does not hand it, so it must never get a partial list.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    function New-GraphGetRequest { param($uri, $tenantid) }

    . (Join-Path $RepoRoot 'Modules/CippExtensions/Public/HIBP/Get-BreachInfo.ps1')

    function New-HttpFailure {
        param([System.Net.HttpStatusCode]$StatusCode)
        [Microsoft.PowerShell.Commands.HttpResponseException]::new(
            "Response status code does not indicate success: $([int]$StatusCode) ($StatusCode).",
            [System.Net.Http.HttpResponseMessage]::new($StatusCode)
        )
    }
}

Describe 'Get-BreachInfo' {
    BeforeEach {
        $script:Requested = [System.Collections.Generic.List[string]]::new()
        $script:FailuresLeft = @{}
        $script:FailWith = [System.Net.HttpStatusCode]::BadGateway
        Mock Start-Sleep {}
        Mock New-GraphGetRequest {
            [pscustomobject]@{ id = 'contoso.com' }
            [pscustomobject]@{ id = 'contoso.onmicrosoft.com' }
        }
        Mock Invoke-RestMethod {
            $script:Requested.Add([string]$Uri)
            $DomainName = [regex]::Match([string]$Uri, 'domain=([^&]+)').Groups[1].Value
            if ($script:FailuresLeft[$DomainName] -gt 0) {
                $script:FailuresLeft[$DomainName]--
                throw (New-HttpFailure -StatusCode $script:FailWith)
            }
            [pscustomobject]@{ email = "adele@$DomainName"; sources = 'Odido.nl'; clientDomain = $DomainName }
        }
    }

    It 'looks up every domain of the tenant once when nothing fails' {
        $Rows = @(Get-BreachInfo -TenantFilter 'contoso.onmicrosoft.com')

        $Rows.clientDomain | Should -Be @('contoso.com', 'contoso.onmicrosoft.com')
        $script:Requested.Count | Should -Be 2
        Should -Invoke Start-Sleep -Times 0 -Exactly
    }

    It 'retries a domain that fails with a transient status and still returns every domain' {
        $script:FailuresLeft['contoso.com'] = 2

        $Rows = @(Get-BreachInfo -TenantFilter 'contoso.onmicrosoft.com')

        $Rows.clientDomain | Should -Be @('contoso.com', 'contoso.onmicrosoft.com')
        @($script:Requested | Where-Object { $_ -match 'domain=contoso\.com$' }).Count | Should -Be 3
        Should -Invoke Start-Sleep -Times 2 -Exactly
    }

    It 'throws when a domain keeps failing, so the caller never gets a partial list' {
        $script:FailuresLeft['contoso.onmicrosoft.com'] = 99

        { Get-BreachInfo -TenantFilter 'contoso.onmicrosoft.com' } | Should -Throw '*502*'
        @($script:Requested | Where-Object { $_ -match 'onmicrosoft' }).Count | Should -Be 4
        Should -Invoke Start-Sleep -Times 3 -Exactly
    }

    It 'does not retry a status that is not transient' {
        $script:FailWith = [System.Net.HttpStatusCode]::Forbidden
        $script:FailuresLeft['contoso.com'] = 99

        { Get-BreachInfo -TenantFilter 'contoso.onmicrosoft.com' } | Should -Throw '*403*'
        $script:Requested.Count | Should -Be 1
        Should -Invoke Start-Sleep -Times 0 -Exactly
    }

    It 'does not retry when there is no response at all' {
        Mock Invoke-RestMethod {
            $script:Requested.Add([string]$Uri)
            throw [System.Net.Http.HttpRequestException]::new('No such host is known.')
        }

        { Get-BreachInfo -TenantFilter 'contoso.onmicrosoft.com' } | Should -Throw '*No such host*'
        $script:Requested.Count | Should -Be 1
    }

    It 'asks for the breach list format on a single domain lookup and retries it too' {
        $script:FailuresLeft['contoso.com'] = 1

        $Rows = @(Get-BreachInfo -Domain 'contoso.com')

        $Rows.Count | Should -Be 1
        $script:Requested[-1] | Should -Be 'https://geoipdb.azurewebsites.net/api/Breach?func=domain&domain=contoso.com&format=breachlist'
        $script:Requested.Count | Should -Be 2
        Should -Invoke New-GraphGetRequest -Times 0 -Exactly
    }
}
