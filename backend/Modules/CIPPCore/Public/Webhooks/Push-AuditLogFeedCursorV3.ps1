function Push-AuditLogFeedCursorV3 {
    <#
    .SYNOPSIS
        Post-execution for an AuditLogFeedBlobsV3 run: moves each feed's LastEndUtc to where its alerts are complete, then
        queues the cycle's next run.
    .DESCRIPTION
        A feed's alerts are complete up to just before its oldest AuditLogFeedBlobs row still pending (a row's RowKey
        starts with its blob's created ticks), or up to ListedThroughUtc when none is left. After a blob run (Run set),
        AuditLogFeedFanOutV3 queues the rows of the cycle not yet queued, if any. Threshold counts and alert rows older
        than 169 hours are removed from AuditLogFeedThresholds.
    .FUNCTIONALITY
        Entrypoint
    #>
    param($Item)

    try {
        $Now = [datetime]::UtcNow
        $BlobTable = Get-CippTable -TableName 'AuditLogFeedBlobs'
        $CursorTable = Get-CippTable -TableName 'AuditLogFeedCursor'
        $Oldest = @{}
        $BlobRows = @(Get-CIPPAzDataTableEntity @BlobTable -Property @('PartitionKey', 'RowKey', 'ContentType', 'Done'))
        foreach ($Row in $BlobRows) {
            if ($Row.Done -eq $true) { continue }
            $Key = '{0}|{1}' -f $Row.PartitionKey, $Row.ContentType
            if (-not $Oldest.ContainsKey($Key) -or [string]::CompareOrdinal($Row.RowKey, $Oldest[$Key]) -lt 0) { $Oldest[$Key] = $Row.RowKey }
        }
        $Cursors = @(Get-CIPPAzDataTableEntity @CursorTable)
        # Cursor key -> the listing start this round moves it to, for the clean-up below.
        $MovedFrom = @{}
        $Updates = foreach ($Cursor in $Cursors) {
            if (-not $Cursor.ListedThroughUtc) { continue }
            $Pending = $Oldest['{0}|{1}' -f $Cursor.PartitionKey, $Cursor.RowKey]
            $End = if ($Pending) { [datetime]::new([long]$Pending.Substring(0, 19), [System.DateTimeKind]::Utc).AddSeconds(-1) } else { ([datetimeoffset]$Cursor.ListedThroughUtc).UtcDateTime }
            # The listing start stays put while the feed is read, and moves in one step once everything up to 15 minutes
            # before the alerts' end is a whole 30 minutes past it: content published late is listed again until then.
            $ListFrom = if ($Cursor.ListFromUtc) { ([datetimeoffset]$Cursor.ListFromUtc).UtcDateTime }
            $NewFrom = $ListFrom
            if ($ListFrom -and ($End - $ListFrom).TotalMinutes -ge 30) {
                $Back = $End.AddMinutes(-15)
                $NewFrom = [datetime]::new($Back.Year, $Back.Month, $Back.Day, $Back.Hour, $Back.Minute, 0, [System.DateTimeKind]::Utc)
            }
            $Moved = $NewFrom -ne $ListFrom
            if (-not $Moved -and $Cursor.LastEndUtc -and ([datetimeoffset]$Cursor.LastEndUtc).UtcDateTime -eq $End) { continue }
            $Update = @{ PartitionKey = $Cursor.PartitionKey; RowKey = $Cursor.RowKey; LastEndUtc = $End; CheckpointUtc = $Now }
            if ($Moved) { $Update.ListFromUtc = $NewFrom; $MovedFrom['{0}|{1}' -f $Cursor.PartitionKey, $Cursor.RowKey] = $NewFrom }
            $Update
        }
        $Updates = @($Updates)
        if ($Updates.Count -gt 0) { $null = Add-CIPPAzDataTableEntity @CursorTable -Entity $Updates -OperationType UpsertMerge }
        # A blob done and past every feed's listing start can no longer be listed again, so its row is not needed.
        $Starts = @{}
        foreach ($Cursor in $Cursors) {
            $Key = '{0}|{1}' -f $Cursor.PartitionKey, $Cursor.RowKey
            $From = $MovedFrom[$Key] ?? $Cursor.ListFromUtc
            if ($From) { $Starts[$Key] = ([datetimeoffset]$From).UtcDateTime.Ticks }
        }
        $Settled = @($BlobRows.Where({ $Key = '{0}|{1}' -f $_.PartitionKey, $_.ContentType; $_.Done -eq $true -and $Starts.ContainsKey($Key) -and [string]::CompareOrdinal($_.RowKey.Substring(0, 19), ('{0:D19}' -f $Starts[$Key])) -lt 0 }))
        if ($Settled.Count -gt 0) { Remove-CIPPAzDataTableEntity @BlobTable -Entity @(foreach ($Row in $Settled) { @{ PartitionKey = $Row.PartitionKey; RowKey = $Row.RowKey } }) -Force }
        Write-Information "AuditLogFeedCursorV3: $($Updates.Count) cursor(s) moved, $($Oldest.Count) feed(s) with blobs pending, $($Settled.Count) settled blob(s) dropped"
        # Counts and claims outlive the furthest back the feed reads (7 days) plus an hour.
        $ThresholdTable = Get-CippTable -TableName 'AuditLogFeedThresholds'
        $Expired = @(Get-CIPPAzDataTableEntity @ThresholdTable -Filter "Timestamp lt datetime'$($Now.AddHours(-169).ToString('yyyy-MM-ddTHH:mm:ssZ'))'" -Property @('PartitionKey', 'RowKey'))
        if ($Expired.Count -gt 0) { Remove-CIPPAzDataTableEntity @ThresholdTable -Entity $Expired -Force }
    } catch {
        Write-LogMessage -API 'AuditLogFeedV3' -message 'Could not move the audit log feed cursors; the next run does' -sev Error -LogData (Get-CippException -Exception $_)
    }
    if ($Item.Parameters.Run) { Push-AuditLogFeedFanOutV3 -Item @{ Parameters = $Item.Parameters } }
}
