# The Defender web content filtering list: live for one tenant, from the stored copy for all of them.

BeforeAll {
    . (Join-Path (Split-Path -Parent (Split-Path -Parent $PSCommandPath)) 'Fixtures/DefenderWebFiltering/Portal.ps1')

    class HttpResponseContext {
        [int]$StatusCode
        [object]$Body
    }
    foreach ($Name in 'Get-CippBulkStatusCode', 'Get-CIPPReportPage') {
        . (Get-ChildItem -Path (Join-Path $script:RepoRoot 'Modules') -Recurse -Filter "$Name.ps1" -File | Select-Object -First 1 -ExpandProperty FullName)
    }
    $script:EndpointPath = Join-Path $script:RepoRoot 'Modules/CIPPHTTP/Public/Entrypoints/HTTP Functions/Security/Defender/Invoke-ListDefenderWebFiltering.ps1'
    . ([ScriptBlock]::Create("using namespace System.Net`n" + (Get-Content -LiteralPath $script:EndpointPath -Raw)))

    function New-Request ([hashtable]$Query) { [pscustomobject]@{ Query = [pscustomobject]$Query; Headers = @{} } }

    function Set-Cached ([string]$Tenant, [string]$Wire, [string]$Status = 'ok') {
        $Policies = if ($Status -eq 'ok') { @($script:Wire.$Wire | ConvertFrom-Json) } else { @() }
        Set-FakeRow $Tenant ([pscustomobject]@{ id = 'DefenderWebFiltering'; status = $Status; error = $(if ($Status -ne 'ok') { 'This CIPP server cannot reach Microsoft''s Defender servers.' }); portalHost = 'h'; policies = $Policies })
    }
}

Describe 'Invoke-ListDefenderWebFiltering' {
    BeforeEach {
        Reset-FakePortal
        Mock Invoke-CIPPRestMethod { Invoke-FakePortal -Uri $Uri -Method $Method -Body $Body }
        Mock New-CIPPDbRequest { Get-FakeRow $TenantFilter }
        Mock Test-Connection { $true }
        Mock Write-LogMessage {}
        Mock Get-Tenants { 'a.com', 'b.com', 'c.com' | ForEach-Object { [pscustomobject]@{ defaultDomainName = $_ } } }
        Mock Get-CIPPDbItem -ParameterFilter { $CountsOnly } {
            foreach ($Tenant in $script:Rows.Keys) { [pscustomobject]@{ PartitionKey = $Tenant; RowKey = 'DefenderWebFiltering-Count'; DataCount = 1 } }
        }
        Mock Get-CIPPDbItem -ParameterFilter { -not $CountsOnly } {
            $Key = $Partition ? $Partition : $TenantFilter
            if ($script:Rows.ContainsKey($Key)) {
                [pscustomobject]@{ PartitionKey = $Key; RowKey = 'DefenderWebFiltering-Count'; DataCount = 1 }
                $script:Rows[$Key]
            }
        }
    }

    It 'declares Security.Defender.Read and accepts tenant groups' {
        $Source = Get-Content -LiteralPath $script:EndpointPath -Raw
        $Source -match '\.FUNCTIONALITY\s*\r?\n\s*(\S+)' | Should -BeTrue
        $Matches[1] | Should -Be 'Entrypoint,TenantGroup'
        $Source -match '\.ROLE\s*\r?\n\s*(\S+)' | Should -BeTrue
        $Matches[1] | Should -Be 'Security.Defender.Read'
    }

    It 'requires a tenant' {
        (Invoke-ListDefenderWebFiltering -Request (New-Request @{})).StatusCode | Should -Be 400
    }

    It 'lists the policies of one tenant live, with category names and no more than the policy' {
        Add-FakePolicy list_all28

        $Response = Invoke-ListDefenderWebFiltering -Request (New-Request @{ tenantFilter = 'a.com' })

        $Response.StatusCode | Should -Be 200
        $Row = $Response.Body[0]
        $Row.Tenant | Should -Be 'a.com'
        $Row.policyName | Should -Be 'CIPPDef all28'
        $Row.blockedCategories | Should -Be @('Cults')
        $Row.auditedCategories | Should -HaveCount 27
        $Row.scope | Should -Be 'All devices'
        $Row.createdBy | Should -Be 'cippservice@contoso.onmicrosoft.com'
        $Row.managedByBaseline | Should -BeFalse
        $Row.PSObject.Properties.Name | Should -Be @('Tenant', 'policyName', 'blockedCategories', 'auditedCategories', 'scope', 'createdBy', 'lastUpdateTime', 'managedByBaseline')
    }

    It 'returns a one element array for one policy and an empty array for none' {
        $None = Invoke-ListDefenderWebFiltering -Request (New-Request @{ tenantFilter = 'a.com' })
        $None.StatusCode | Should -Be 200
        , $None.Body | Should -BeOfType [object[]]
        $None.Body | Should -HaveCount 0

        Add-FakePolicy list_all28
        $One = Invoke-ListDefenderWebFiltering -Request (New-Request @{ tenantFilter = 'a.com' })
        , $One.Body | Should -BeOfType [object[]]
        $One.Body | Should -HaveCount 1
    }

    It 'shows an id it does not know as Unknown (id)' {
        Add-FakePolicy list_unknown
        (Invoke-ListDefenderWebFiltering -Request (New-Request @{ tenantFilter = 'a.com' })).Body[0].auditedCategories | Should -Be @('Unknown (99999)')
    }

    It 'shows the device group ids of a scoped policy and marks only the exact CIPP name as the baseline policy' {
        Add-FakePolicy list_all28 @{ PolicyName = 'CIPP Web Content Filtering'; RbacGroupIds = @(1, 2) }
        Add-FakePolicy list_all28 @{ PolicyName = 'cipp web content filtering' }
        Add-FakePolicy list_all28 @{ PolicyName = "CIPP Web Content Filtering`u{200B}" }

        $Body = (Invoke-ListDefenderWebFiltering -Request (New-Request @{ tenantFilter = 'a.com' })).Body

        $Body[0].scope | Should -Be '1, 2'
        $Body[0].managedByBaseline | Should -BeTrue
        $Body[1].managedByBaseline | Should -BeFalse
        $Body[2].managedByBaseline | Should -BeFalse
    }

    It 'returns 500 with what happened when the live read fails, never an empty list' {
        $script:Portal.Hosts = @()

        $Response = Invoke-ListDefenderWebFiltering -Request (New-Request @{ tenantFilter = 'a.com' })

        $Response.StatusCode | Should -Be 500
        $Response.Body.Results | Should -BeLike "*did not return this tenant's policies*"
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Error' -and $tenant -eq 'a.com' }
    }

    It 'reads every collected tenant from the stored copy for All Tenants and names those left out as failed' {
        Set-Cached 'a.com' list_two
        Set-Cached 'b.com' list_all28 'unavailable'

        $Response = Invoke-ListDefenderWebFiltering -Request (New-Request @{ tenantFilter = 'AllTenants'; manualPagination = $true })

        $Response.StatusCode | Should -Be 207
        $Response.Body.Metadata.FailedTenants | Should -Be 1
        $Response.Body.Results | Should -HaveCount 2
        $Response.Body.Results.Tenant | Should -Be @('a.com', 'a.com')
        $Response.Body.Results[0].CacheTimestamp | Should -Not -BeNullOrEmpty
        @($script:Portal.Requests) | Should -HaveCount 0
    }

    It 'returns the whole All Tenants report without paging' {
        Set-Cached 'a.com' list_two
        Set-Cached 'c.com' list_all28

        $Response = Invoke-ListDefenderWebFiltering -Request (New-Request @{ tenantFilter = 'AllTenants' })

        $Response.StatusCode | Should -Be 200
        $Response.Body | Should -HaveCount 3
    }

    It 'returns 404 with what to do when nothing is stored for one tenant' {
        $Response = Invoke-ListDefenderWebFiltering -Request (New-Request @{ tenantFilter = 'a.com'; UseReportDB = $true })

        $Response.StatusCode | Should -Be 404
        $Response.Body.Results | Should -BeLike '*Select Sync first. A tenant without Defender*'
    }

    It 'returns 500 with the reason when the stored copy of one tenant says it could not be read' {
        Set-Cached 'a.com' list_all28 'unavailable'

        $Response = Invoke-ListDefenderWebFiltering -Request (New-Request @{ tenantFilter = 'a.com'; UseReportDB = $true })

        $Response.StatusCode | Should -Be 500
        $Response.Body.Results | Should -BeLike '*cannot reach Microsoft*'
    }
}
