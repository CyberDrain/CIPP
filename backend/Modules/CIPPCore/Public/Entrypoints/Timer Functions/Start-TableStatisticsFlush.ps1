function Start-TableStatisticsFlush {
    <#
    .SYNOPSIS
    Timer function that saves the last 15 minutes' table storage request counts
    .DESCRIPTION
    Takes the per-table, per-method request counts AzBobbyTables kept since the last run and resets them. Saves one row
    per table in the TableStatistics table (one partition per UTC day, kept 90 days by Start-TableCleanup) and the
    day's rows in table-stats-yyyyMMdd.json in the log directory, kept 14 days, which CIPP Monitor reads. Only table
    names and counts are kept, never keys or values.

    A later run in the same hour adds to that hour's counts from the day's file instead of replacing them.

    .FUNCTIONALITY
    Internal
    #>
    [CmdletBinding(SupportsShouldProcess = $true)]
    param()

    if (-not $PSCmdlet.ShouldProcess('Start-TableStatisticsFlush', 'Save table storage request counts')) { return }

    try {
        $Stats = @(Get-AzDataTableStatistic -Reset)
        if ($Stats.Count -eq 0) { return }

        # Runs every 15 minutes, so each window falls within one UTC hour whatever the instance time zone.
        $Now = [DateTime]::UtcNow
        $At = $Now.AddMinutes(-5)
        $Day = $At.ToString('yyyyMMdd')
        $Hour = $At.Hour

        $LogDirectory = $null
        try { $LogDirectory = [Craft.Services.LogBridge]::GetLogDirectory() } catch { $LogDirectory = $null }
        $FilePath = if ($LogDirectory) { [System.IO.Path]::Combine($LogDirectory, "table-stats-$Day.json") } else { $null }

        $Rows = [System.Collections.Generic.List[object]]::new()
        $ByKey = @{}
        if ($FilePath -and [System.IO.File]::Exists($FilePath)) {
            $Existing = [CIPP.CippJson]::ConvertFromJson([System.IO.File]::ReadAllText($FilePath))
            foreach ($Row in $Existing.rows) {
                $Rows.Add($Row)
                $ByKey["$($Row.hour)|$($Row.table)|$($Row.method)"] = $Row
            }
        }

        foreach ($Stat in $Stats) {
            $Key = "$Hour|$($Stat.Table)|$($Stat.Method)"
            $Row = $ByKey[$Key]
            if ($null -eq $Row) {
                $Row = [ordered]@{ hour = $Hour; table = $Stat.Table; method = $Stat.Method; requests = 0L; bytesSent = 0L; bytesReceived = 0L; errors = 0L; throttled = 0L }
                $Rows.Add($Row)
                $ByKey[$Key] = $Row
            }
            $Row.requests = [long]$Row.requests + $Stat.Requests
            $Row.bytesSent = [long]$Row.bytesSent + $Stat.BytesSent
            $Row.bytesReceived = [long]$Row.bytesReceived + $Stat.BytesReceived
            $Row.errors = [long]$Row.errors + $Stat.Errors
            $Row.throttled = [long]$Row.throttled + $Stat.Throttled
        }

        $HourRows = @{}
        foreach ($Row in $Rows) {
            if ([int]$Row.hour -ne $Hour) { continue }
            if (-not $HourRows.ContainsKey($Row.table)) { $HourRows[$Row.table] = [System.Collections.Generic.List[object]]::new() }
            $HourRows[$Row.table].Add($Row)
        }

        $Entities = foreach ($TableName in $HourRows.Keys) {
            $Methods = $HourRows[$TableName]
            $Entity = @{
                PartitionKey  = $Day
                RowKey        = '{0:D2}-{1}' -f $Hour, $TableName
                Hour          = $Hour
                Table         = $TableName
                Requests      = 0L
                BytesSent     = 0L
                BytesReceived = 0L
                Errors        = 0L
                Throttled     = 0L
                Methods       = [CIPP.CippJson]::ToJson(@($Methods), 5)
            }
            foreach ($Method in $Methods) {
                $Entity.Requests += [long]$Method.requests
                $Entity.BytesSent += [long]$Method.bytesSent
                $Entity.BytesReceived += [long]$Method.bytesReceived
                $Entity.Errors += [long]$Method.errors
                $Entity.Throttled += [long]$Method.throttled
            }
            $Entity
        }

        $Table = Get-CIPPTable -TableName 'TableStatistics'
        Add-CIPPAzDataTableEntity @Table -Entity @($Entities) -Force | Out-Null

        if ($FilePath) {
            $Json = [CIPP.CippJson]::ToJson([ordered]@{ date = $At.ToString('yyyy-MM-dd'); updatedUtc = $Now.ToString('o'); rows = @($Rows) }, 5)
            # Written beside and renamed over, so a reader never sees half a file.
            $TempPath = "$FilePath.tmp"
            [System.IO.File]::WriteAllText($TempPath, $Json)
            [System.IO.File]::Move($TempPath, $FilePath, $true)

            $Cutoff = 'table-stats-{0}.json' -f $Now.AddDays(-14).ToString('yyyyMMdd')
            foreach ($OldFile in [System.IO.Directory]::GetFiles($LogDirectory, 'table-stats-*.json')) {
                if ([string]::CompareOrdinal([System.IO.Path]::GetFileName($OldFile), $Cutoff) -lt 0) { [System.IO.File]::Delete($OldFile) }
            }
        }
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        Write-LogMessage -API 'TableStatistics' -message "Failed to save table storage request counts: $($ErrorMessage.NormalizedError)" -sev Error -LogData $ErrorMessage
    }
}
