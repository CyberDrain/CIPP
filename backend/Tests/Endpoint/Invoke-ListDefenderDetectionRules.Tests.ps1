BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    Add-Type -Path (Join-Path $RepoRoot 'Shared/CIPPSharp/bin/CIPPSharp.dll') -ErrorAction SilentlyContinue

    class HttpResponseContext {
        [int]$StatusCode
        [object]$Body
    }

    function Get-CIPPDefenderDetectionRule { param($TenantFilter) }
    function Get-CIPPDbItem { param($TenantFilter, $Type, $Partition, [switch]$CountsOnly) }
    function Get-Tenants { param($TenantFilter, [switch]$IncludeErrors) }
    function Get-NormalizedError { param($Message) $Message }
    function Get-CippException { param($Exception) [pscustomobject]@{ NormalizedError = $Exception.Exception.Message } }
    function Write-LogMessage { param($headers, $API, $tenant, $message, $sev, $LogData) }
    foreach ($Helper in 'Get-CippErrorStatusCode.ps1', 'Get-CippBulkStatusCode.ps1', 'Get-CIPPReportPage.ps1') {
        . (Get-ChildItem -Path (Join-Path $RepoRoot 'Modules') -Recurse -Filter $Helper -File | Select-Object -First 1 -ExpandProperty FullName)
    }

    $script:EndpointPath = Join-Path $RepoRoot 'Modules/CIPPHTTP/Public/Entrypoints/HTTP Functions/Security/Defender/Invoke-ListDefenderDetectionRules.ps1'
    . ([ScriptBlock]::Create("using namespace System.Net`n" + (Get-Content -LiteralPath $script:EndpointPath -Raw)))

    function New-Request ([hashtable]$Query) { [pscustomobject]@{ Query = [pscustomobject]$Query; Headers = @{} } }
    function New-Cache ([string]$Tenant, [int]$Rows) {
        $script:Cache[$Tenant] = @(
            [pscustomobject]@{ PartitionKey = $Tenant; RowKey = 'DefenderDetectionRules-Count'; DataCount = $Rows; Timestamp = '2026-12-25T03:00:00Z' }
            for ($Index = 1; $Index -le $Rows; $Index++) {
                [pscustomobject]@{ PartitionKey = $Tenant; RowKey = "DefenderDetectionRules-$Tenant-$Index"; Data = (@{ id = "$Tenant-$Index"; displayName = "Rule $Index"; state = 'On'; queryText = 'EmailEvents' } | ConvertTo-Json -Compress); Timestamp = '2026-12-25T03:00:00Z' }
            }
        )
    }
}

Describe 'Invoke-ListDefenderDetectionRules' {
    BeforeEach {
        $script:Cache = @{}
        Mock Write-LogMessage {}
        Mock Get-CIPPDefenderDetectionRule { @{ id = 'a'; displayName = 'One'; queryText = 'EmailEvents' }; @{ id = 'b'; displayName = 'Two'; queryText = 'EmailEvents' } }
        Mock Get-Tenants { 'a.com', 'b.com', 'c.com' | ForEach-Object { [pscustomobject]@{ defaultDomainName = $_ } } }
        Mock Get-CIPPDbItem -ParameterFilter { $CountsOnly } {
            foreach ($Tenant in $script:Cache.Keys) { $script:Cache[$Tenant].Where({ $_.RowKey -eq 'DefenderDetectionRules-Count' }) }
        }
        Mock Get-CIPPDbItem -ParameterFilter { -not $CountsOnly } {
            $Key = $Partition ?? $TenantFilter
            if ($script:Cache.ContainsKey($Key)) { $script:Cache[$Key] }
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
        (Invoke-ListDefenderDetectionRules -Request (New-Request @{})).StatusCode | Should -Be 400
        Should -Invoke Get-CIPPDefenderDetectionRule -Times 0 -Exactly
    }

    It 'reads one tenant live and stamps the tenant on every rule' {
        $Response = Invoke-ListDefenderDetectionRules -Request (New-Request @{ tenantFilter = 'a.com' })
        $Response.StatusCode | Should -Be 200
        $Response.Body.id | Should -Be @('a', 'b')
        $Response.Body.Tenant | Should -Be @('a.com', 'a.com')
        Should -Invoke Get-CIPPDefenderDetectionRule -Times 1 -Exactly -ParameterFilter { $TenantFilter -ceq 'a.com' }
        Should -Invoke Get-CIPPDbItem -Times 0 -Exactly
    }

    It 'returns an empty array for a tenant without rules' {
        Mock Get-CIPPDefenderDetectionRule {}
        $Response = Invoke-ListDefenderDetectionRules -Request (New-Request @{ tenantFilter = 'a.com' })
        $Response.StatusCode | Should -Be 200
        , $Response.Body | Should -BeOfType [object[]]
        $Response.Body | Should -HaveCount 0
    }

    It 'returns 500 with the reason when the live read fails' {
        Mock Get-CIPPDefenderDetectionRule { throw "CIPP can't read this tenant's custom detections yet. Refresh the tenant's permissions (CPV), then try again. A new permission can take up to an hour to work." }
        $Response = Invoke-ListDefenderDetectionRules -Request (New-Request @{ tenantFilter = 'a.com' })
        $Response.StatusCode | Should -Be 500
        $Response.Body.Results | Should -BeLike "*Refresh the tenant's permissions (CPV), then try again. A new permission can take up to an hour to work."
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Error' -and $tenant -eq 'a.com' }
    }

    It 'reads one tenant from the cache when asked, paged or not: <Paged>' -ForEach @(
        @{ Paged = $false }
        @{ Paged = $true }
    ) {
        New-Cache 'a.com' 1
        $Response = Invoke-ListDefenderDetectionRules -Request (New-Request @{ tenantFilter = 'a.com'; UseReportDB = $true; manualPagination = $Paged })
        $Response.StatusCode | Should -Be 200
        $Rows = @(if ($Paged) { $Response.Body.Results } else { $Response.Body })
        $Rows.id | Should -Be 'a.com-1'
        $Rows.Tenant | Should -Be 'a.com'
        $Rows.CacheTimestamp | Should -Be '2026-12-25T03:00:00Z'
        Should -Invoke Get-CIPPDefenderDetectionRule -Times 0 -Exactly
    }

    It 'tells a tenant that was never synced from one without rules' {
        $Never = Invoke-ListDefenderDetectionRules -Request (New-Request @{ tenantFilter = 'a.com'; UseReportDB = $true })
        $Never.StatusCode | Should -Be 404
        $Never.Body.Results | Should -BeLike '*Sync the report data first*'
        New-Cache 'a.com' 0
        $None = Invoke-ListDefenderDetectionRules -Request (New-Request @{ tenantFilter = 'a.com'; UseReportDB = $true })
        $None.StatusCode | Should -Be 200
        @($None.Body) | Should -HaveCount 0
    }

    It 'returns 500 for a partly written or unreadable snapshot' {
        New-Cache 'a.com' 1
        $script:Cache['a.com'][0].DataCount = 2
        $Partial = Invoke-ListDefenderDetectionRules -Request (New-Request @{ tenantFilter = 'a.com'; UseReportDB = $true })
        $Partial.StatusCode | Should -Be 500
        $Partial.Body.Results | Should -BeLike '*incomplete*'
        $script:Cache['a.com'][0].DataCount = 1
        $script:Cache['a.com'][1].Data = 'not json'
        (Invoke-ListDefenderDetectionRules -Request (New-Request @{ tenantFilter = 'a.com'; UseReportDB = $true })).StatusCode | Should -Be 500
    }

    It 'reads every cached tenant for AllTenants and skips the ones never synced' {
        New-Cache 'a.com' 2
        New-Cache 'c.com' 1
        $Response = Invoke-ListDefenderDetectionRules -Request (New-Request @{ tenantFilter = 'AllTenants' })
        $Response.StatusCode | Should -Be 200
        $Response.Body.Tenant | Should -Be @('a.com', 'a.com', 'c.com')
        Should -Invoke Get-CIPPDefenderDetectionRule -Times 0 -Exactly
    }

    It 'returns 207 when one tenant fails and 500 when every tenant fails' {
        New-Cache 'a.com' 1
        New-Cache 'b.com' 1
        Mock Get-CIPPDbItem -ParameterFilter { $Partition -eq 'b.com' } { throw 'storage unavailable' }
        $Some = Invoke-ListDefenderDetectionRules -Request (New-Request @{ tenantFilter = 'AllTenants' })
        $Some.StatusCode | Should -Be 207
        $Some.Body.Tenant | Should -Be 'a.com'
        Mock Get-CIPPDbItem -ParameterFilter { $Partition } { throw 'storage unavailable' }
        $All = Invoke-ListDefenderDetectionRules -Request (New-Request @{ tenantFilter = 'AllTenants' })
        $All.StatusCode | Should -Be 500
        $All.Body.Results | Should -BeLike 'Failed to read*'
    }

    It 'pages AllTenants by whole tenants, without gaps, repeats or out of scope tenants' {
        foreach ($Name in 'a.com', 'b.com', 'c.com', 'gone.com') { New-Cache $Name 250 }
        $Seen = [System.Collections.Generic.List[string]]::new()
        $Token = $null
        $Pages = 0
        do {
            $Query = @{ tenantFilter = 'AllTenants'; manualPagination = $true; PageSize = 250 }
            if ($Token) { $Query.nextLink = $Token }
            $Response = Invoke-ListDefenderDetectionRules -Request (New-Request $Query)
            $Response.StatusCode | Should -Be 200
            $Seen.AddRange([string[]]@($Response.Body.Results.id))
            $Token = $Response.Body.Metadata.nextLink
            $Pages++
        } while ($Token -and $Pages -lt 10)
        $Pages | Should -Be 3
        @($Seen | Select-Object -Unique) | Should -HaveCount 750
        $Seen.Where({ $_ -like 'gone.com-*' }) | Should -HaveCount 0
    }

    It 'counts a failed tenant on a page and carries on' {
        New-Cache 'a.com' 250
        New-Cache 'b.com' 250
        Mock Get-CIPPDbItem -ParameterFilter { $Partition -eq 'a.com' } { throw 'storage unavailable' }
        $Query = @{ tenantFilter = 'AllTenants'; manualPagination = $true; PageSize = 250 }
        $Failed = Invoke-ListDefenderDetectionRules -Request (New-Request $Query)
        $Failed.StatusCode | Should -Be 207
        $Failed.Body.Metadata.FailedTenants | Should -Be 1
        $Query.nextLink = $Failed.Body.Metadata.nextLink
        $Next = Invoke-ListDefenderDetectionRules -Request (New-Request $Query)
        $Next.StatusCode | Should -Be 200
        @($Next.Body.Results.Tenant | Select-Object -Unique) | Should -Be @('b.com')
    }
}
