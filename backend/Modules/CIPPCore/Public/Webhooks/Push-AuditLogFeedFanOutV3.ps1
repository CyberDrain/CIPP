function Push-AuditLogFeedFanOutV3 {
    <#
    .SYNOPSIS
        Queues pending AuditLogFeedBlobs rows as one run of blob batch tasks.
    .DESCRIPTION
        Post-execution of the AuditLogFeedListV3 run, and of each AuditLogFeedBlobsV3 run while rows are left. Rows go out
        oldest first in tasks of 64 (tenants together, so a task builds few prefilters), every due row in one run: a
        listing reads at most 2 hours of a feed, which bounds how many blobs a tenant adds per cycle. AuditLogFeedCursorV3
        follows each run and queues the next until every row has been queued once this cycle.

        Queuing a row counts an attempt (Attempts, LastQueuedUtc) before its task runs, so a blob whose task dies without
        a word is still counted, and a run only takes rows not queued since the cycle began (CycleStartUtc), so a cycle
        cannot loop on rows that keep failing; the next tick tries them again. A row queued 5 times is dropped with a log
        entry, so one bad blob cannot hold a tenant's cursor for good. With nothing to queue, the cursors move now.
    .FUNCTIONALITY
        Entrypoint
    #>
    param($Item)

    $CycleId = [string]$Item.Parameters.CycleId
    $CycleStart = if ($Item.Parameters.CycleStartUtc) { ([datetimeoffset]$Item.Parameters.CycleStartUtc).UtcDateTime } else { [datetime]::UtcNow }
    $Run = [int]$Item.Parameters.Run
    try {
        $Now = [datetime]::UtcNow
        $BlobTable = Get-CippTable -TableName 'AuditLogFeedBlobs'
        $Rows = @(Get-CIPPAzDataTableEntity @BlobTable -Property @('PartitionKey', 'RowKey', 'TenantFilter', 'ContentType', 'ContentUri', 'Attempts', 'LastQueuedUtc', 'Done', 'LastError')).Where({ $_.Done -ne $true })
        $Poisoned = @($Rows.Where({ [int]$_.Attempts -ge 5 }))
        if ($Poisoned.Count -gt 0) {
            foreach ($Tenant in ($Poisoned | Group-Object PartitionKey)) {
                Write-LogMessage -API 'AuditLogFeedV3' -tenant $Tenant.Group[0].TenantFilter -message "$($Tenant.Count) audit log content blob(s) could not be processed in 5 attempts and were skipped; alerts in them are not sent. The last error was: $($Tenant.Group[0].LastError)" -sev Error
            }
            Remove-CIPPAzDataTableEntity @BlobTable -Entity @(foreach ($Row in $Poisoned) { @{ PartitionKey = $Row.PartitionKey; RowKey = $Row.RowKey } }) -Force
        }
        $Due = @($Rows.Where({ [int]$_.Attempts -lt 5 -and -not ($_.LastQueuedUtc -and ([datetimeoffset]$_.LastQueuedUtc).UtcDateTime -ge $CycleStart) }) | Sort-Object PartitionKey, RowKey)
        $Take = $Due.Count
        if ($Take -eq 0) {
            # After a blob run the cursor post-exec that called us has just moved them, unless rows were dropped since.
            if ($Run -eq 0 -or $Poisoned.Count -gt 0) { Push-AuditLogFeedCursorV3 -Item @{ Parameters = @{ CycleId = $CycleId } } }
            return
        }
        $Taken = $Due[0..($Take - 1)]
        # A task keeps a tenant whole where it can, since Account Monitoring reads and writes a tenant's state in one pass over
        # its blobs. 128 blobs is as many as a task's payload takes (the orchestrator allows 64 KB); a tenant with more, which
        # only happens while it catches up, is cut into tasks of 128.
        $Chunks = @(
            $Chunk = [System.Collections.Generic.List[object]]::new()
            foreach ($Tenant in ($Taken | Group-Object PartitionKey)) {
                if ($Chunk.Count -gt 0 -and $Chunk.Count + $Tenant.Count -gt 128) { , $Chunk.ToArray(); $Chunk = [System.Collections.Generic.List[object]]::new() }
                if ($Tenant.Count -gt 128) {
                    for ($i = 0; $i -lt $Tenant.Count; $i += 128) { , @($Tenant.Group[$i..([Math]::Min($i + 127, $Tenant.Count - 1))]) }
                } else {
                    $Chunk.AddRange([object[]]$Tenant.Group)
                }
            }
            if ($Chunk.Count -gt 0) { , $Chunk.ToArray() }
        )
        $Batch = foreach ($Chunk in $Chunks) {
            [pscustomobject]@{
                FunctionName = 'AuditLogFeedBlobsV3'
                CycleId      = $CycleId
                Tenants      = @(foreach ($Tenant in ($Chunk | Group-Object PartitionKey)) {
                        [pscustomobject]@{
                            TenantFilter = $Tenant.Group[0].TenantFilter; TenantId = $Tenant.Name
                            Blobs        = @(foreach ($Row in $Tenant.Group) { [pscustomobject]@{ RowKey = $Row.RowKey; ContentType = $Row.ContentType; contentUri = $Row.ContentUri } })
                        }
                    })
            }
        }
        $null = Add-CIPPAzDataTableEntity @BlobTable -Entity @(foreach ($Row in $Taken) { @{ PartitionKey = $Row.PartitionKey; RowKey = $Row.RowKey; Attempts = [int]$Row.Attempts + 1; LastQueuedUtc = $Now } }) -OperationType UpsertMerge
        $null = Start-CIPPOrchestrator -InputObject ([pscustomobject]@{
                # Later runs of a cycle share the first one's name family, so the timer sees the cycle as still going.
                OrchestratorName = if ($Run -eq 0) { 'AuditLogFeedBlobsV3' } else { "AuditLogFeedBlobsV3-$([guid]::NewGuid())" }
                AllowCollision   = $Run -gt 0
                Batch            = @($Batch)
                SkipLog          = $true
                Priority         = 0
                PostExecution    = @{ FunctionName = 'AuditLogFeedCursorV3'; Parameters = @{ CycleId = $CycleId; CycleStartUtc = $CycleStart.ToString('o'); Run = $Run + 1 } }
            })
        Write-Information "AuditLogFeedFanOutV3: run $Run, $(@($Batch).Count) task(s) for $Take of $($Due.Count) blob(s) due"
    } catch {
        Write-LogMessage -API 'AuditLogFeedV3' -message 'Could not queue the audit log blob batches; the next tick queues them' -sev Error -LogData (Get-CippException -Exception $_)
    }
}
