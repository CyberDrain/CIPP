# Storage sums the 15-minute TableStatistics rows per table and method over the window, busiest writer first, and lists each time bucket's tables.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    Add-Type -Path (Join-Path $RepoRoot 'Shared/CIPPSharp/bin/CIPPSharp.dll')

    class HttpResponseContext {
        [int]$StatusCode
        [object]$Body
    }
    $Accelerators = [psobject].Assembly.GetType('System.Management.Automation.TypeAccelerators')
    if (-not $Accelerators::Get.ContainsKey('HttpStatusCode')) {
        $Accelerators::Add('HttpStatusCode', [System.Net.HttpStatusCode])
    }

    function Get-CIPPTable { param($TableName) @{ Context = $TableName } }
    function Get-CIPPAzDataTableEntity { param($Context, $Filter) }
    function Get-CippException { param($Exception) @{ NormalizedError = "$Exception" } }
    function Write-LogMessage { param($API, $message, $sev, $LogData) }

    . (Join-Path $RepoRoot 'Modules/CIPPHTTP/Public/Entrypoints/HTTP Functions/CIPP/Settings/Invoke-ListInstanceDiagnostics.ps1')

    function New-StatRow {
        param($Table, $Hour, $Minute, $Methods)
        $Json = [CIPP.CippJson]::ToJson(@($Methods), 5)
        $Requests = 0; $BytesSent = 0
        foreach ($Method in $Methods) { $Requests += $Method.requests; $BytesSent += $Method.bytesSent }
        [pscustomobject]@{ PartitionKey = 'd'; RowKey = ('{0:D2}{1:D2}-{2}' -f $Hour, [int]$Minute, $Table); Hour = $Hour; Minute = $Minute; Table = $Table; Requests = $Requests; BytesSent = $BytesSent; Methods = $Json }
    }
}

Describe 'Invoke-ListInstanceDiagnostics Storage' {
    BeforeEach {
        $script:Filters = [System.Collections.Generic.List[string]]::new()
        Mock Get-CIPPAzDataTableEntity {
            $script:Filters.Add($Filter)
            if ($Context -ne 'TableStatistics') { return }
            New-StatRow -Table 'Config' -Hour 0 -Methods @(@{ method = 'GET'; requests = 4; bytesSent = 0; bytesReceived = 100; errors = 0; throttled = 0 })
            New-StatRow -Table 'CippLogs' -Hour 23 -Minute 45 -Methods @(
                @{ method = 'BATCH'; requests = 2; bytesSent = 5000; bytesReceived = 20; errors = 1; throttled = 0; errorCodes = @{ '409' = 1 } }
                @{ method = 'GET'; requests = 3; bytesSent = 0; bytesReceived = 300; errors = 0; throttled = 1 }
            )
        }
    }

    It 'reads one partition per day of the window and sums each table, busiest writer first' {
        $Response = Invoke-ListInstanceDiagnostics -Request ([pscustomobject]@{ Params = @{ CIPPEndpoint = 'ListInstanceDiagnostics' }; Query = [pscustomobject]@{ Action = 'Storage'; Hours = 48 } })

        $Response.StatusCode | Should -Be 200
        $script:Filters.Count | Should -BeIn 2, 3
        $script:Filters[0] | Should -Match "^PartitionKey eq '\d{8}' and RowKey ge '\d{2}'$"
        $script:Filters[-1] | Should -Be ("PartitionKey eq '{0}'" -f [DateTime]::UtcNow.ToString('yyyyMMdd'))

        $Tables = $Response.Body.Results.Tables
        $Tables[0].Table | Should -Be 'CippLogs'
        $Days = $script:Filters.Count
        $Tables[0].Requests | Should -Be (5 * $Days)
        $Tables[0].BytesSent | Should -Be (5000 * $Days)
        $Tables[0].Errors | Should -Be (1 * $Days)
        $Tables[0].Throttled | Should -Be (1 * $Days)
        ($Tables[0].Methods | Where-Object Method -EQ 'BATCH').BytesSent | Should -Be (5000 * $Days)
        $Tables[0].ErrorCodes['409'] | Should -Be (1 * $Days)
        ($Tables[0].Methods | Where-Object Method -EQ 'BATCH').ErrorCodes['409'] | Should -Be (1 * $Days)
        ($Tables[0].Methods | Where-Object Method -EQ 'GET').ErrorCodes.Count | Should -Be 0
        $Tables[1].Table | Should -Be 'Config'

        $Response.Body.Results.BucketMinutes | Should -Be 60
        $Buckets = $Response.Body.Results.Buckets
        $Buckets.Count | Should -Be (2 * $Days)
        $Buckets[-2].Time | Should -Be ('{0}T00:00:00Z' -f [DateTime]::UtcNow.ToString('yyyy-MM-dd'))
        $Buckets[-1].Time | Should -Be ('{0}T23:00:00Z' -f [DateTime]::UtcNow.ToString('yyyy-MM-dd'))
        $Buckets[-1].Tables[0].Table | Should -Be 'CippLogs'
        $Buckets[-1].Tables[0].Requests | Should -Be 5
        $Buckets[-1].Tables[0].BytesSent | Should -Be 5000
        $Buckets[-1].Tables[0].Methods.BATCH | Should -Be 2
        $Buckets[-1].Tables[0].Methods.GET | Should -Be 3
    }

    It 'keeps 15-minute buckets for a day or less and puts rows without a minute in the first' {
        $Response = Invoke-ListInstanceDiagnostics -Request ([pscustomobject]@{ Params = @{ CIPPEndpoint = 'ListInstanceDiagnostics' }; Query = [pscustomobject]@{ Action = 'Storage'; Hours = 24 } })

        $Response.Body.Results.BucketMinutes | Should -Be 15
        $Today = [DateTime]::UtcNow.ToString('yyyy-MM-dd')
        $Stamps = @($Response.Body.Results.Buckets.Time)
        $Stamps | Should -Contain ('{0}T00:00:00Z' -f $Today)
        $Stamps | Should -Contain ('{0}T23:45:00Z' -f $Today)
        $Stamps[-1] | Should -Be ('{0}T23:45:00Z' -f $Today)
    }
}
