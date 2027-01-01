BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $FunctionPath = Get-ChildItem -Path (Join-Path $RepoRoot 'Modules') -Recurse -Filter 'Start-TableCleanup.ps1' -File |
        Select-Object -First 1 -ExpandProperty FullName

    function New-AzDataTableContext { param($ConnectionString) }
    function Get-AzDataTable { param($Context) }
    function Start-CIPPOrchestrator { param($InputObject) }

    . $FunctionPath
}

Describe 'Start-TableCleanup Graph request cache tables' {
    BeforeEach {
        Mock New-AzDataTableContext {}
        Mock Get-AzDataTable { @('cacheusers', 'cacheauditLogssignInsfilteripAddresseq1', 'CacheCapabilities', 'cachelicenses', 'cacheQuarantineMessages', 'CippLogs') }
        Mock Start-CIPPOrchestrator {}
    }

    It 'adds a 24 hour, keys-only, 1000-row rule for each Graph cache table and none for fixed cache tables' {
        Start-TableCleanup
        Should -Invoke Start-CIPPOrchestrator -Times 1 -Exactly -ParameterFilter {
            $Rules = @($InputObject.Batch | Where-Object { $_.RawDelete -and $_.TableName -like 'cache*' })
            $Cutoff = (Get-Date).AddHours(-24).ToUniversalTime().ToString('yyyy-MM-ddTHH')
            $Rules.Count -eq 2 -and
            ($Rules.TableName -join ',') -eq 'cacheusers,cacheauditLogssignInsfilteripAddresseq1' -and
            @($Rules | Where-Object { $_.DataTableProps.First -eq 1000 -and $_.DataTableProps.Filter -like "Timestamp lt datetime'$Cutoff*" -and -not ($_.DataTableProps.Property -contains 'Data') }).Count -eq 2 -and
            @($InputObject.Batch | Where-Object { $_.TableName -eq 'cacheQuarantineMessages' }).Count -eq 1
        }
    }

    It 'deletes day-partitioned history raw, since a partition range already returns every part row' {
        Start-TableCleanup
        Should -Invoke Start-CIPPOrchestrator -Times 1 -Exactly -ParameterFilter {
            $Rules = @($InputObject.Batch | Where-Object { $_.TableName -in 'TableStatistics', 'AlertRunHistory' })
            $Rules.Count -eq 2 -and @($Rules | Where-Object { $_.RawDelete -and $_.DataTableProps.Filter -like 'PartitionKey lt *' }).Count -eq 2
        }
    }

    It 'still queues the other cleanup rules when listing tables fails' {
        Mock Get-AzDataTable { throw 'boom' }
        Start-TableCleanup 3>$null
        Should -Invoke Start-CIPPOrchestrator -Times 1 -Exactly -ParameterFilter {
            @($InputObject.Batch | Where-Object { $_.RawDelete -and $_.TableName -like 'cache*' }).Count -eq 0 -and @($InputObject.Batch | Where-Object { $_.TableName -eq 'CippReportingDB' }).Count -eq 1
        }
    }
}

Describe 'Start-TableCleanup audit log feed rows' {
    BeforeEach {
        Mock New-AzDataTableContext {}
        Mock Get-AzDataTable { @() }
        Mock Start-CIPPOrchestrator {}
    }

    It 'drops blob rows older than 8 days and the per-log rows of the replaced Account Monitoring poller, keys only' {
        Start-TableCleanup
        Should -Invoke Start-CIPPOrchestrator -Times 1 -Exactly -ParameterFilter {
            $Blobs = @($InputObject.Batch | Where-Object { $_.TableName -eq 'AuditLogFeedBlobs' })
            $Poller = @($InputObject.Batch | Where-Object { $_.TableName -eq 'AccountMonitorFeed' })
            $Cutoff = (Get-Date).AddDays(-8).ToUniversalTime().ToString('yyyy-MM-ddTHH')
            $Blobs.Count -eq 1 -and $Blobs[0].DataTableProps.Filter -like "Timestamp lt datetime'$Cutoff*" -and
            $Poller.Count -eq 1 -and $Poller[0].DataTableProps.Filter -eq "RowKey eq 'Audit.AzureActiveDirectory' or RowKey eq 'Audit.Exchange'" -and
            @(($Blobs + $Poller).DataTableProps.Property | Sort-Object -Unique) -join ',' -eq 'ETag,PartitionKey,RowKey'
        }
    }
}
