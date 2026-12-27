BeforeAll {
    $Backend = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
    $script:OriginalTenantId = $env:TenantID
    class HttpResponseContext {
        [int]$StatusCode
        [object]$Body
    }

    foreach ($Helper in 'New-GraphGetRequest', 'New-GraphBulkRequest', 'Get-Tenants', 'Get-NormalizedError', 'Write-LogMessage') {
        . (Join-Path $Backend "Modules/CIPPCore/Public/GraphHelper/$Helper.ps1")
    }
    . (Join-Path $Backend 'Modules/CIPPCore/Public/Get-CIPPReportPage.ps1')
    . (Join-Path $Backend 'Modules/CIPPCore/Public/Get-CIPPCrossTenantPartner.ps1')
    . (Join-Path $Backend 'Modules/CIPPCore/Public/Get-CippErrorStatusCode.ps1')
    $Path = Join-Path $Backend 'Modules/CIPPHTTP/Public/Entrypoints/HTTP Functions/Tenant/Administration/CrossTenant/Invoke-ListCrossTenantAccess.ps1'
    . ([scriptblock]::Create("using namespace System.Net`n" + (Get-Content -LiteralPath $Path -Raw)))
}
AfterAll {
    $env:TenantID = $script:OriginalTenantId
}

Describe 'ListCrossTenantAccess' {
    BeforeEach {
        $env:TenantID = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'
        $script:Request = @{ Query = @{ tenantFilter = $env:TenantID; UseReportDB = 'false' } }
        Mock Get-Tenants {
            if ($TenantFilter -in 'home.example', 'initial.home.example') {
                [pscustomobject]@{ customerId = $env:TenantID; Excluded = $false }
            }
        }
        Mock New-GraphGetRequest {
            if ($uri -like '*/default') { [pscustomobject]@{ id = 'default' } }
        }
        Mock New-GraphBulkRequest { throw 'Unexpected partner lookup' }
        Mock Write-LogMessage {}
        Mock Get-CIPPReportPage { @{ Results = @([pscustomobject]@{ id = 'cached' }) } }
    }

    It 'returns the default when delegated policy reads are denied for <Selector>' -ForEach @(
        @{ Selector = 'AAAAAAAA-AAAA-4AAA-8AAA-AAAAAAAAAAAA' }
        @{ Selector = 'home.example' }
        @{ Selector = 'initial.home.example' }
    ) {
        $script:Request.Query.tenantFilter = $Selector
        Mock New-GraphGetRequest { throw 'Insufficient privileges' } -ParameterFilter { -not $AsApp }
        $Response = Invoke-ListCrossTenantAccess -Request $script:Request
        $Response.StatusCode | Should -Be 200
        @($Response.Body).Count | Should -Be 1
        $Response.Body[0].isDefault | Should -BeTrue
        foreach ($Resource in 'default', 'partners') {
            Should -Invoke New-GraphGetRequest -Exactly -Times 1 -ParameterFilter {
                $uri -eq "https://graph.microsoft.com/v1.0/policies/crossTenantAccessPolicy/$Resource" -and
                $tenantid -eq $env:TenantID -and $AsApp -and -not $NoAuthCheck
            }
        }
        Should -Invoke New-GraphGetRequest -Exactly -Times 2
        Should -Invoke New-GraphBulkRequest -Exactly -Times 0
    }

    It 'keeps the partner id, display name, domain and row flags' {
        Mock New-GraphGetRequest {
            [pscustomobject]@{ tenantId = 'cccccccc-cccc-4ccc-8ccc-cccccccccccc' }
        } -ParameterFilter { $uri -like '*/partners' }
        Mock New-GraphBulkRequest {
            @{ id = $Requests[0].id; body = @{ displayName = 'Partner'; defaultDomainName = 'partner.example' } }
        }
        $Response = Invoke-ListCrossTenantAccess -Request $script:Request
        $Response.StatusCode | Should -Be 200
        @($Response.Body).Count | Should -Be 2
        $Response.Body[0].isDefault | Should -BeTrue
        $Response.Body[1].isDefault | Should -BeFalse
        $Response.Body[1].id | Should -Be 'cccccccc-cccc-4ccc-8ccc-cccccccccccc'
        $Response.Body[1].partnerName | Should -Be 'Partner'
        $Response.Body[1].partnerDomain | Should -Be 'partner.example'
    }

    It 'keeps <Customer> delegated even with an application override in the query' -ForEach @(
        @{ Customer = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb' }
        @{ Customer = 'customer.example' }
    ) {
        $script:Request.Query.tenantFilter = $Customer
        $script:Request.Query.AsApp = $true
        Mock Get-Tenants { [pscustomobject]@{ customerId = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb'; Excluded = $false } }
        (Invoke-ListCrossTenantAccess -Request $script:Request).StatusCode | Should -Be 200
        Should -Invoke New-GraphGetRequest -Exactly -Times 2 -ParameterFilter {
            $tenantid -eq $Customer -and -not $AsApp -and -not $NoAuthCheck
        }
    }

    It 'does not switch identity on a delegated customer denial' {
        $script:Request.Query.tenantFilter = 'customer.example'
        Mock New-GraphGetRequest { throw 'Insufficient privileges' }
        (Invoke-ListCrossTenantAccess -Request $script:Request).StatusCode | Should -Be 500
        Should -Invoke New-GraphGetRequest -Exactly -Times 1
        Should -Invoke New-GraphGetRequest -Exactly -Times 0 -ParameterFilter { $AsApp }
    }

    It 'propagates a denied <Resource> read without retry or partial rows' -ForEach @(
        @{ Resource = 'default'; Calls = 1 }
        @{ Resource = 'partners'; Calls = 2 }
    ) {
        Mock New-GraphGetRequest { throw [UnauthorizedAccessException]::new('Access denied') } -ParameterFilter { $uri -like "*/$Resource" }
        $Response = Invoke-ListCrossTenantAccess -Request $script:Request
        $Response.StatusCode | Should -Be 403
        $Response.Body | Should -Be 'Access denied'
        Should -Invoke New-GraphGetRequest -Exactly -Times $Calls
        Should -Invoke New-GraphGetRequest -Exactly -Times 0 -ParameterFilter { -not $AsApp -or $NoAuthCheck }
    }

    It 'fails before name lookup when the partner list contains an invalid ID' {
        Mock New-GraphGetRequest {
            [pscustomobject]@{ tenantId = 'cccccccc-cccc-4ccc-8ccc-cccccccccccc' }
            [pscustomobject]@{ tenantId = 'invalid' }
        } -ParameterFilter { $uri -like '*/partners' }
        $Response = Invoke-ListCrossTenantAccess -Request $script:Request
        $Response.StatusCode | Should -Be 500
        $Response.Body | Should -Match 'valid tenant ID'
        Should -Invoke New-GraphBulkRequest -Exactly -Times 0
    }

    It 'stops before reading partners if the default policy is missing' {
        Mock New-GraphGetRequest { $null }
        (Invoke-ListCrossTenantAccess -Request $script:Request).StatusCode | Should -Be 500
        Should -Invoke New-GraphGetRequest -Exactly -Times 1
    }

    It 'refuses an ambiguous domain before making a Graph call' {
        $script:Request.Query.tenantFilter = 'home.example'
        Mock Get-Tenants {
            [pscustomobject]@{ customerId = $env:TenantID; Excluded = $false }
            [pscustomobject]@{ customerId = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb'; Excluded = $false }
        }
        (Invoke-ListCrossTenantAccess -Request $script:Request).StatusCode | Should -Be 400
        Should -Invoke New-GraphGetRequest -Exactly -Times 0
    }

    It 'never opts in to app-only access without a configured home ID' {
        $env:TenantID = ''
        (Invoke-ListCrossTenantAccess -Request $script:Request).StatusCode | Should -Be 200
        Should -Invoke New-GraphGetRequest -Exactly -Times 0 -ParameterFilter { $AsApp }
    }

    It 'keeps the collector helper delegated by default' {
        $null = Get-CIPPCrossTenantPartner -TenantFilter $env:TenantID
        Should -Invoke New-GraphGetRequest -Exactly -Times 1 -ParameterFilter { -not $AsApp -and -not $NoAuthCheck }
    }

    It 'refuses to use the helper in application mode for a customer' {
        { Get-CIPPCrossTenantPartner -TenantFilter 'customer.example' -AsApp } | Should -Throw '*primary partner tenant ID*'
        Should -Invoke New-GraphGetRequest -Exactly -Times 0
    }

    It 'leaves cached and AllTenants requests on the report path' {
        $script:Request.Query.UseReportDB = 'true'
        (Invoke-ListCrossTenantAccess -Request $script:Request).Body.id | Should -Be 'cached'
        $script:Request.Query = @{ tenantFilter = 'AllTenants'; UseReportDB = 'false' }
        (Invoke-ListCrossTenantAccess -Request $script:Request).Body.id | Should -Be 'cached'
        Should -Invoke Get-CIPPReportPage -Exactly -Times 2
        Should -Invoke New-GraphGetRequest -Exactly -Times 0
        Should -Invoke Get-Tenants -Exactly -Times 0
    }

    It 'does not infer a home tenant from a missing or multi-valued selector' {
        foreach ($Query in @(@{}, @{ tenantFilter = ' ' }, @{ tenantFilter = @($env:TenantID, 'customer.example') })) {
            (Invoke-ListCrossTenantAccess -Request @{ Query = $Query }).StatusCode | Should -Be 400
        }
        Should -Invoke New-GraphGetRequest -Exactly -Times 0
    }
}
