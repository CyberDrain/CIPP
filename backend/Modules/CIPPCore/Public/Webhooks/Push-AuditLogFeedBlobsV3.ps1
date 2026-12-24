function Push-AuditLogFeedBlobsV3 {
    <#
    .SYNOPSIS
        Downloads one batch of AuditLogFeedBlobs rows, of any tenants, and sends the alerts their records match.
    .DESCRIPTION
        For a tenant Account Monitoring covers, the records it reads are kept as well, and the tenant's records are judged together
        after the last blob (Invoke-CIPPAccountMonitorCheck, then Update-CIPPAccountMonitorDetection).
        A tenant's work is finished as soon as its last blob is in (its records judged, its threshold counts and the ids it saw
        written), and nothing is kept for it after that; a tenant whose last blob never comes in has all its blobs read again.
        The batch's blobs download 16 at a time, the next starting as each finishes (Get-CIPPAuditLogContent -Blobs), and
        each goes through the engine as it arrives, exactly as in a tenant's own feed task: records Get-CIPPAuditLogPrefilter rules out are never built, and
        Test-CIPPAuditLogRules matches the rest, claims each alert by record Id, sends it and stores its AuditLogs row.
        A finished blob's row is deleted; a failed one stays, with LastError, for the next tick (its attempt was counted
        when it was queued). A blob evaluated
        again sends nothing twice, since its alerts are already claimed. The task's totals go to AuditLogFeedCycles.

        Threshold rules (Get-CIPPAuditLogPrefilter Thresholds) are counted, never matched record by record. Each blob's
        counts per identity and 10-minute bucket go to AuditLogFeedThresholds as one row per rule, bucket and blob (a map of
        identity to count), so a blob evaluated twice counts once however many identities it holds, and the identity's counts
        from every task and run are summed from there. A window reaching the rule's Count within its Minutes is alerted by the
        task that moves the identity's '<tenant id>|alert' row (AlertedThroughUtc) forward: an insert, or an ETag-checked
        update, so of two tasks seeing the same burst only one write lands, and the other re-reads and finds it covered.
        An alert carries the count and up to 5 sample records, and quiets the identity for the rule for an hour or the
        rule's Minutes, whichever is longer. The alert carries the identity's latest record of the batch, the one that took
        the count over the threshold; no other records are kept.
    .FUNCTIONALITY
        Entrypoint
    #>
    [CmdletBinding()]
    param($Item)

    $Now = [datetime]::UtcNow
    $BlobTable = Get-CippTable -TableName 'AuditLogFeedBlobs'
    $Prefilters = @{}
    $Tenants = @{}
    # The task's tenants Account Monitoring covers, with their settings: the same blobs serve it and the alerts.
    $MonitorSettings = @{}
    if (@($Item.Tenants.Blobs.ContentType).Where({ $_ -in 'Audit.AzureActiveDirectory', 'Audit.Exchange' }, 'First').Count -gt 0) {
        $TaskTenants = [System.Collections.Generic.HashSet[string]]::new([string[]]@($Item.Tenants.TenantId), [System.StringComparer]::OrdinalIgnoreCase)
        foreach ($Covered in @(Get-CIPPAccountMonitorTenant)) {
            if ($Covered.Source -ne 'Conflict' -and $Covered.Settings.Paused -ne $true -and $TaskTenants.Contains([string]$Covered.Tenant.customerId)) { $MonitorSettings[[string]$Covered.Tenant.customerId] = $Covered.Settings }
        }
    }
    $MonitorRecords = @{}
    $Blobs = @(foreach ($Tenant in $Item.Tenants) {
            $Tenants[[string]$Tenant.TenantId] = [string]$Tenant.TenantFilter
            $Prefilters[[string]$Tenant.TenantId] = Get-CIPPAuditLogPrefilter -TenantFilter $Tenant.TenantFilter -Monitor:$MonitorSettings.ContainsKey([string]$Tenant.TenantId)
            foreach ($Blob in $Tenant.Blobs) {
                [pscustomobject]@{ TenantFilter = $Tenant.TenantFilter; TenantId = $Tenant.TenantId; RowKey = $Blob.RowKey; ContentType = $Blob.ContentType; contentUri = $Blob.contentUri }
            }
        })
    if ($Blobs.Count -eq 0) { return }
    # Microsoft's blobs of one stream repeat the records of the blobs before them, so a record is only worked on the first time it
    # is seen: SeenSets holds, per tenant, the first 18 characters of the ids this tenant's earlier tasks consumed in the last 6 hours
    # (AuditLogFeedSeen rows, cleaned by Start-TableCleanup), and NewIds what this task adds, written once the tenant's work is done.
    # A tenant's set is read when its first blob is parsed (LoadSeen) and dropped when its last blob is in.
    $SeenTable = Get-CippTable -TableName 'AuditLogFeedSeen'
    $SeenSets = @{}
    $NewIds = @{}
    $LoadSeen = {
        param($TenantId)
        $Set = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        $From = '{0:D19}' -f [datetime]::UtcNow.AddHours(-6).Ticks
        $Table = Get-CippTable -TableName 'AuditLogFeedSeen'
        foreach ($Row in @(Get-CIPPAzDataTableEntity @Table -Filter ("PartitionKey eq '{0}' and RowKey ge '{1}'" -f (ConvertTo-CIPPODataFilterValue -Value $TenantId -Type String), $From))) {
            $Set.UnionWith([string[]]([string]$Row.Ids).Split(' ', [System.StringSplitOptions]::RemoveEmptyEntries))
        }
        , $Set
    }
    $Finished = [System.Collections.Generic.List[object]]::new()
    $Failed = [System.Collections.Generic.List[object]]::new()
    $Totals = @{ Records = 0; Evaluated = 0; Matched = 0; Thresholds = 0; SeenSkipped = 0 }
    # Everything below is per tenant id and dropped once the tenant's last blob is in: the engine's directory memo; the blobs read;
    # threshold count rows by RowKey, identities counted per threshold, and each identity's latest record (built from its blob
    # as the blob is read, so no blob's index outlives it) per '<threshold>`n<identity>', the record an alert carries.
    $Memos = @{}
    $TenantRows = @{}
    $CountRows = @{}
    $Touched = @{}
    $Latest = @{}
    $ThresholdTable = $null
    $Alerts = [System.Collections.Generic.List[object]]::new()

    try {
        $WaitSw = [System.Diagnostics.Stopwatch]::StartNew()
        Get-CIPPAuditLogContent -Blobs $Blobs -Prefilters $Prefilters -Seen $SeenSets -SeenLoader $LoadSeen -MaxConcurrency 16 | ForEach-Object {
            $Got = $_
            try {
                $WaitMs = $WaitSw.Elapsed.TotalMilliseconds
                $Blob = $_.Blob
                $TenantId = [string]$_.TenantId
                $Memo = $Memos[$TenantId]
                if ($_.TenantDone) { $Memos.Remove($TenantId) }
                if ($_.Error) {
                    $Failed.Add(@{ PartitionKey = $Blob.TenantId; RowKey = $Blob.RowKey; LastError = [string]$_.Error })
                    return
                }
                $BlobIds = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
                foreach ($Count in @($_.Counts)) {
                    if ($null -eq $Count) { continue }
                    # A threshold rule counts only the log it reads, as a single-record rule matches only its own.
                    if ([string]$Prefilters[$TenantId].Thresholds[$Count.Threshold].Rule.LogType -notin '', $Blob.ContentType) { continue }
                    $RuleKey = [string]$Prefilters[$TenantId].Thresholds[$Count.Threshold].Rule.RuleId
                    if (-not $Touched.ContainsKey($TenantId)) { $Touched[$TenantId] = @{}; $CountRows[$TenantId] = @{}; $Latest[$TenantId] = @{} }
                    $Group = $Touched[$TenantId][$Count.Threshold]
                    if ($null -eq $Group) { $Group = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase); $Touched[$TenantId][$Count.Threshold] = $Group }
                    $TenantLatest = $Latest[$TenantId]
                    # Per 10-minute bucket, each identity's count, and each identity's latest record, in one pass over the records of the
                    # rule's operations (Indices).
                    $ByBucket = @{}
                    $Moved = [System.Collections.Generic.Dictionary[string, int]]::new()
                    $Values = $Count.Index.Values
                    foreach ($i in $Count.Indices) {
                        $RecordId = if ($Values.Length -gt 4) { [string]$Values[4][$i] }
                        if ($RecordId) {
                            $RecordId = $RecordId.Substring(0, [Math]::Min(18, $RecordId.Length))
                            if ($SeenSets[$TenantId].Contains($RecordId)) { $Totals.SeenSkipped++; continue }
                            [void]$BlobIds.Add($RecordId)
                        }
                        $When = [string]$Values[3][$i]
                        $Bucket = if ($When.Length -gt 15) { $When.Substring(0, 15) } else { $When }
                        $Who = ([string]$Values[2][$i]).ToLowerInvariant()
                        $Counts = $ByBucket[$Bucket]
                        if ($null -eq $Counts) { $Counts = [System.Collections.Generic.Dictionary[string, int]]::new(); $ByBucket[$Bucket] = $Counts }
                        $Seen = 0
                        $null = $Counts.TryGetValue($Who, [ref]$Seen)
                        $Counts[$Who] = $Seen + 1
                        $null = $Group.Add($Who)
                        $Key = "$($Count.Threshold)`n$Who"
                        $Last = $TenantLatest[$Key]
                        if ($null -eq $Last -or [string]::CompareOrdinal($When, $Last.Time) -ge 0) { $TenantLatest[$Key] = @{ Time = $When; Record = $null }; $Moved[$Key] = $i }
                    }
                    if ($Moved.Count -gt 0) {
                        $Built = [CIPP.CippJson]::ConvertFromIndex($Count.Index, [int[]]@($Moved.Values))
                        $k = 0
                        foreach ($Key in $Moved.Keys) { $TenantLatest[$Key].Record = $Built[$k]; $k++ }
                    }
                    # One count row per rule, bucket and blob, however many identities the blob holds.
                    foreach ($Bucket in $ByBucket.Keys) {
                        $RowKey = '{0}|{1}|{2}' -f $RuleKey, $Bucket, $Blob.RowKey
                        $CountRows[$TenantId][$RowKey] = @{ PartitionKey = $TenantId; RowKey = $RowKey; Bucket = $Bucket; Counts = [string]([CIPP.CippJson]::ToJson($ByBucket[$Bucket], 2) ?? (ConvertTo-Json -InputObject $ByBucket[$Bucket] -Compress)) }
                    }
                }
                $Totals.Records += $_.RecordCount
                # One read of the blob serves both consumers: each record goes to the alert rules when the prefilter says an alert
                # rule wants it (AlertFlags; by its Operation when there is no prefilter), and to Account Monitoring by its Operation.
                $Prefilter = $Prefilters[$TenantId]
                $Monitored = $MonitorSettings.ContainsKey($TenantId)
                $Records = [System.Collections.Generic.List[object]]::new()
                $ForMonitor = [System.Collections.Generic.List[object]]::new()
                # AlertFlags (indexed blobs): false for a record kept for Account Monitoring alone, which the alert engine need not judge.
                $AlertFlags = $_.AlertFlags
                $At = -1
                foreach ($Record in $_.Records) {
                    $At++
                    $Operation = [string]$Record.Operation
                    $Route = $null
                    if ($null -eq $Prefilter) {
                        $Route = [pscustomobject]@{ Alert = $true; Monitor = $Monitored }
                    } elseif (-not $Prefilter.Route.TryGetValue($Operation, [ref]$Route)) {
                        $Route = [pscustomobject]@{ Alert = $false; Monitor = $false }
                        foreach ($Entry in $Prefilter.Index) {
                            if ($Entry.Literals.Contains($Operation) -or $Entry.Patterns.Where({ $_.IsMatch($Operation) }, 'First').Count -gt 0) {
                                if ($Entry.Monitor) { $Route.Monitor = $true } else { $Route.Alert = $true }
                            }
                        }
                        $Prefilter.Route[$Operation] = $Route
                    }
                    $ForAlert = $Route.Alert
                    if ($null -ne $AlertFlags) { $ForAlert = $AlertFlags[$At] }
                    if ($ForAlert) { $Records.Add($Record) }
                    if ($Route.Monitor) { $ForMonitor.Add($Record) }
                }
                $Result = $null
                if ($Records.Count -gt 0) {
                    $Totals.Evaluated += $Records.Count
                    $Memo ??= [pscustomobject]@{ Tenant = $Blob.TenantFilter; UserLookup = $null; GroupLookup = $null; DeviceLookup = $null; ServicePrincipalLookup = $null }
                    if (-not $_.TenantDone) { $Memos[$TenantId] = $Memo }
                    $script:AuditRuleSearchLookups = $Memo
                    $Result = Test-CIPPAuditLogRules -TenantFilter $Blob.TenantFilter -Rows $Records -CallerSweepsCachePartition -LogType $Blob.ContentType
                    $script:AuditRuleSearchLookups = $null
                    if ($Result.Error) {
                        $Failed.Add(@{ PartitionKey = $Blob.TenantId; RowKey = $Blob.RowKey; LastError = [string]$Result.Error })
                        return
                    }
                    $Totals.Matched += [int]$Result.MatchedLogs
                }
                if ($ForMonitor.Count -gt 0) {
                    if (-not $MonitorRecords.ContainsKey($TenantId)) { $MonitorRecords[$TenantId] = [System.Collections.Generic.List[object]]::new() }
                    $MonitorRecords[$TenantId].AddRange($ForMonitor)
                }
                foreach ($Record in $_.Records) {
                    $RecordId = [string]$Record.Id
                    if ($RecordId) { [void]$BlobIds.Add($RecordId.Substring(0, [Math]::Min(18, $RecordId.Length))) }
                }
                if ($BlobIds.Count -gt 0) {
                    if (-not $NewIds.ContainsKey($TenantId)) { $NewIds[$TenantId] = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase) }
                    $SeenSets[$TenantId].UnionWith($BlobIds)
                    $NewIds[$TenantId].UnionWith($BlobIds)
                }
                $Totals.SeenSkipped += [int]$_.SeenSkipped
                if (-not $TenantRows.ContainsKey($TenantId)) { $TenantRows[$TenantId] = [System.Collections.Generic.List[object]]::new() }
                $TenantRows[$TenantId].Add(@{ PartitionKey = $Blob.TenantId; RowKey = $Blob.RowKey })
                # Per-blob timing for profiling; Debug, so production logging leaves it out.
                Write-Debug ('AuditLogFeedV3 PROFILE {0} {1} records={2} kept={3} matched={4} skipped={5} waitMs={6:F0} parseMs={7:F0} rulesMs={8:F0} alertMs={9:F0} monRecs={10} indexMs={11:F0}' -f $Blob.TenantFilter, ($Blob.ContentType -replace 'Audit\.', ''), $_.RecordCount, $Records.Count, [int]$Result.MatchedLogs, $_.Skipped, ($WaitMs - $_.ParseMs), $_.ParseMs, ($WaitSw.Elapsed.TotalMilliseconds - $WaitMs - [double]$Result.AlertMs), [double]$Result.AlertMs, $ForMonitor.Count, $_.IndexMs)
                $WaitSw.Restart()
            } finally {
                # The tenant's last blob is in: its records are judged, its counts and the ids it saw are written, and its state is dropped.
                if ($Got.TenantDone) {
                    $TenantId = [string]$Got.TenantId
                    $TenantFilter = $Tenants[$TenantId]
                    $TenantError = $null
                    if ($MonitorRecords.ContainsKey($TenantId)) {
                        # Account Monitoring judges the tenant's records together, once, in time order. A tenant whose pass fails has its blobs
                        # read again next round: the hits it already wrote are written again under the same keys.
                        try {
                            $MonitorSw = [System.Diagnostics.Stopwatch]::StartNew()
                            $Hits = @(Invoke-CIPPAccountMonitorCheck -TenantFilter $TenantFilter -CustomerId $TenantId -Records $MonitorRecords[$TenantId] -Settings $MonitorSettings[$TenantId])
                            $CheckMs = $MonitorSw.Elapsed.TotalMilliseconds
                            if ($Hits.Count -gt 0) { Update-CIPPAccountMonitorDetection -TenantFilter $TenantFilter -CustomerId $TenantId -Hits $Hits -Settings $MonitorSettings[$TenantId] }
                            Write-Debug ('AuditLogFeedV3 MONITOR {0} records={1} hits={2} checkMs={3:F0} updateMs={4:F0}' -f $TenantFilter, $MonitorRecords[$TenantId].Count, $Hits.Count, $CheckMs, ($MonitorSw.Elapsed.TotalMilliseconds - $CheckMs))
                        } catch {
                            $TenantError = [string]$_.Exception.Message
                            Write-LogMessage -API 'AccountMonitor' -tenant $TenantFilter -message "Account Monitoring could not check the new activity, and tries again next round: $($_.Exception.Message)" -sev Error -LogData (Get-CippException -Exception $_)
                        }
                        $MonitorRecords.Remove($TenantId)
                    }
                    if ($Touched.ContainsKey($TenantId)) {
                        try {
                            $ThresholdTable ??= Get-CippTable -TableName 'AuditLogFeedThresholds'
                            if ($CountRows[$TenantId].Count -gt 0) { Add-CIPPAzDataTableEntity @ThresholdTable -Entity @($CountRows[$TenantId].Values) -Force }
                            foreach ($T in $Touched[$TenantId].Keys) {
                                $Group = $Touched[$TenantId][$T]
                                # A blob whose threshold records were all seen already left the group empty: nothing new to count.
                                if ($Group.Count -eq 0) { continue }
                                $Threshold = $Prefilters[$TenantId].Thresholds[[int]$T]
                                $RuleKey = [string]$Threshold.Rule.RuleId -replace "'", "''"
                                $Span = [Math]::Ceiling($Threshold.Minutes / 10)
                                $Quiet = [Math]::Max(60, $Threshold.Minutes)
                                # Every task's counts for the rule in this tenant, ours included, from a window before the oldest we added.
                                $From = $null
                                foreach ($Row in $CountRows[$TenantId].Values) {
                                    if ($Row.RowKey.StartsWith("$($Threshold.Rule.RuleId)|") -and ($null -eq $From -or [string]::CompareOrdinal($Row.Bucket, $From) -lt 0)) { $From = $Row.Bucket }
                                }
                                $From = [datetime]::ParseExact("$($From)0", 'yyyy-MM-ddTHH:mm', [cultureinfo]::InvariantCulture, [System.Globalization.DateTimeStyles]'AssumeUniversal, AdjustToUniversal').AddMinutes(-10 * $Span).ToString('yyyy-MM-ddTHH:mm').Substring(0, 15)
                                # One row per bucket and blob (RowKey '<rule>|<bucket>|<blob>'), each a map of identity to count.
                                $Buckets = @{}
                                foreach ($Row in @(Get-CIPPAzDataTableEntity @ThresholdTable -Filter "PartitionKey eq '$TenantId' and RowKey ge '$RuleKey|$From' and RowKey lt '$RuleKey|~'")) {
                                    # A hashtable: member lookup by name on an object with thousands of members is a scan each time.
                                    $Map = try { ConvertFrom-Json -InputObject ([string]$Row.Counts) -AsHashtable } catch { $null }
                                    if ($null -eq $Map) { continue }
                                    foreach ($Who in $Group) {
                                        $Seen = $Map[$Who]
                                        if (-not $Seen) { continue }
                                        if (-not $Buckets.ContainsKey($Who)) { $Buckets[$Who] = @{} }
                                        $Buckets[$Who][$Row.Bucket] = [int]$Buckets[$Who][$Row.Bucket] + [int]$Seen
                                    }
                                }
                                foreach ($Who in $Buckets.Keys) {
                                    $Times = @(foreach ($Bucket in $Buckets[$Who].Keys) { [pscustomobject]@{ At = [datetime]::ParseExact("$($Bucket)0", 'yyyy-MM-ddTHH:mm', [cultureinfo]::InvariantCulture, [System.Globalization.DateTimeStyles]'AssumeUniversal, AdjustToUniversal'); Count = $Buckets[$Who][$Bucket] } }) | Sort-Object At
                                    # The windows, ending at each bucket, that reach the count; in time order.
                                    $Windows = @(foreach ($End in $Times) {
                                            $Sum = 0
                                            foreach ($Other in $Times) { if ($Other.At -le $End.At -and $Other.At -gt $End.At.AddMinutes(-10 * $Span)) { $Sum += $Other.Count } }
                                            if ($Sum -ge $Threshold.Count) { [pscustomobject]@{ End = $End.At.AddMinutes(10); Count = $Sum } }
                                        })
                                    if ($Windows.Count -eq 0) { continue }
                                    $AlertKey = $Who -replace "[\\/#?|\x00-\x1f']", '_'
                                    for ($Attempt = 1; $Attempt -le 5; $Attempt++) {
                                        $State = Get-CIPPAzDataTableEntity @ThresholdTable -Filter "PartitionKey eq '$TenantId|alert' and RowKey eq '$RuleKey|$AlertKey'"
                                        $Through = if ($State.AlertedThroughUtc) { ([datetimeoffset]$State.AlertedThroughUtc).UtcDateTime } else { [datetime]::MinValue }
                                        $Fired = [System.Collections.Generic.List[object]]::new()
                                        foreach ($Window in $Windows) {
                                            if ($Window.End -le $Through) { continue }
                                            # Reported at its busiest window before the identity goes quiet.
                                            $Burst = $Window
                                            foreach ($Later in $Windows) { if ($Later.End -ge $Window.End -and $Later.End -lt $Window.End.AddMinutes($Quiet) -and $Later.Count -gt $Burst.Count) { $Burst = $Later } }
                                            $Fired.Add($Burst)
                                            $Through = $Window.End.AddMinutes($Quiet)
                                        }
                                        if ($Fired.Count -eq 0) { break }
                                        $Claim = @{ PartitionKey = "$TenantId|alert"; RowKey = "$($Threshold.Rule.RuleId)|$AlertKey"; AlertedThroughUtc = $Through; Count = $Fired[-1].Count }
                                        try {
                                            if ($State) {
                                                $Claim.ETag = $State.ETag
                                                Update-CIPPAzDataTableEntity @ThresholdTable -Entity $Claim -OperationType UpdateReplace
                                            } else {
                                                Add-CIPPAzDataTableEntity @ThresholdTable -Entity $Claim
                                            }
                                        } catch {
                                            # Another task moved the row first: read it again and alert only what it left.
                                            continue
                                        }
                                        foreach ($Burst in $Fired) { $Alerts.Add([pscustomobject]@{ TenantId = $TenantId; Threshold = $Threshold; Who = $Who; Latest = $Latest[$TenantId]["$T`n$Who"]; End = $Burst.End; Count = $Burst.Count }) }
                                        break
                                    }
                                }
                            }
                        } catch {
                            # Counts are kept per blob and alerts are claimed, so the tenant's blobs are counted again next round.
                            $TenantError ??= "Could not count the threshold rules: $($_.Exception.Message)"
                            Write-Information "AuditLogFeedBlobsV3: could not count the threshold rules for $($TenantFilter): $($_.Exception.Message)"
                        }
                        $Touched.Remove($TenantId)
                        $CountRows.Remove($TenantId)
                        $Latest.Remove($TenantId)
                    }
                    $DoneRows = $TenantRows[$TenantId]
                    if ($null -ne $DoneRows) {
                        if ($TenantError) {
                            foreach ($Row in $DoneRows) { $Failed.Add(@{ PartitionKey = $Row.PartitionKey; RowKey = $Row.RowKey; LastError = $TenantError }) }
                        } else {
                            $Finished.AddRange($DoneRows)
                        }
                        $TenantRows.Remove($TenantId)
                    }
                    # Written last: a task that stops before this reads the tenant's blobs again, and what it already sent is claimed and counted by
                    # key. A tenant whose Account Monitoring pass or threshold count failed is left out, so its records are judged again.
                    if (-not $TenantError -and $NewIds[$TenantId].Count -gt 0) {
                        try {
                            $null = Add-CIPPAzDataTableEntity @SeenTable -Entity @{ PartitionKey = $TenantId; RowKey = '{0:D19}-{1}' -f [datetime]::UtcNow.Ticks, [guid]::NewGuid().ToString('N').Substring(0, 8); Ids = [string]::Join(' ', $NewIds[$TenantId]) } -Force
                        } catch {
                            Write-Information "AuditLogFeedBlobsV3: could not record the records seen for $($TenantFilter): $($_.Exception.Message)"
                        }
                    }
                    $SeenSets.Remove($TenantId)
                    $NewIds.Remove($TenantId)
                    $Prefilters.Remove($TenantId)
                }
            }
        }
    } catch {
        Write-Information "AuditLogFeedBlobsV3: the batch stopped: $($_.Exception.Message)"
    }
    $script:AuditRuleSearchLookups = $null
    # A tenant whose last blob never came in (the batch stopped) has all its blobs read again next round.
    foreach ($DoneRows in $TenantRows.Values) {
        foreach ($Row in $DoneRows) { $Failed.Add(@{ PartitionKey = $Row.PartitionKey; RowKey = $Row.RowKey; LastError = 'The batch stopped before the tenant''s last blob was read' }) }
    }

    $CIPPURL = $null
    foreach ($Alert in $Alerts) {
        $TenantId, $Threshold, $Who = $Alert.TenantId, $Alert.Threshold, $Alert.Who
        try {
            $TenantFilter = $Tenants[$TenantId]
            # The identity's latest record of the batch, the one that took the count over the threshold.
            $SampleRecords = @($Alert.Latest.Record)
            $Rule = $Threshold.Rule
            if (-not $CIPPURL) {
                $ConfigTable = Get-CippTable -tablename Config
                $CIPPURL = 'https://{0}' -f (Get-CIPPAzDataTableEntity @ConfigTable -Filter "PartitionKey eq 'InstanceProperties' and RowKey eq 'CIPPURL'").Value
            }
            $Data = [pscustomobject]@{
                Id                    = 'threshold-{0}-{1}-{2:yyyyMMddHHmm}' -f $Rule.RuleId, ($Who -replace '[\\/#?]', '_'), $Alert.End
                CreationTime          = $Alert.End.ToString('yyyy-MM-ddTHH:mm:ss')
                Operation             = "$($Alert.Count) x $($Threshold.Operations -join ' / ')"
                UserId                = $Who
                Workload              = $SampleRecords[0].Workload
                RecordType            = $SampleRecords[0].RecordType
                ClientIP              = $SampleRecords[0].ClientIP
                ObjectId              = @($SampleRecords.ObjectId) -join ', '
                CIPPAction            = $Rule.Actions
                CIPPBecActions        = $Rule.BecActions
                CIPPClause            = '{0} of {1} by {2} within {3} minutes (threshold {4})' -f $Alert.Count, ($Threshold.Operations -join ', '), $Who, $Threshold.Minutes, $Threshold.Count
                CIPPAlertComment      = $Rule.AlertComment
                CIPPRuleId            = $Rule.RuleId
                CIPPCustomSubject     = $Rule.CustomSubject
                CIPPPsaTicketPriority = $Rule.PsaTicketPriority
                CIPPThresholdCount    = $Alert.Count
                AuditRecord           = [string]([CIPP.CippJson]::ToJson($SampleRecords, 10) ?? (ConvertTo-Json -InputObject $SampleRecords -Depth 10 -Compress))
            }
            $Rows = [System.Collections.Generic.List[object]]::new()
            Invoke-CippWebhookProcessing -Data $Data -CIPPURL $CIPPURL -TenantFilter $TenantFilter -AlertComment $Rule.AlertComment -PendingAuditLogWrites $Rows
            if ($Rows.Count -gt 0) {
                $AuditLogTable = Get-CIPPTable -TableName 'AuditLogs'
                Add-CIPPAzDataTableEntity @AuditLogTable -Entity $Rows.ToArray() -Force
            }
            $Totals.Matched++
            $Totals.Thresholds++
        } catch {
            Write-Information "AuditLogFeedBlobsV3: could not send the threshold alert for $Who in $($Tenants[$TenantId]): $($_.Exception.Message)"
        }
    }

    # Kept as done until the feed's listing start passes the blob, so listing the same range again does not queue it twice.
    if ($Finished.Count -gt 0) { $null = Add-CIPPAzDataTableEntity @BlobTable -Entity @(foreach ($Row in $Finished) { @{ PartitionKey = $Row.PartitionKey; RowKey = $Row.RowKey; Done = $true; LastError = '' } }) -OperationType UpsertMerge }
    if ($Failed.Count -gt 0) { $null = Add-CIPPAzDataTableEntity @BlobTable -Entity $Failed.ToArray() -OperationType UpsertMerge }
    if ($Item.CycleId) {
        try {
            $CycleTable = Get-CippTable -TableName 'AuditLogFeedCycles'
            $Done = [datetime]::UtcNow
            $null = Add-CIPPAzDataTableEntity @CycleTable -Entity @{
                PartitionKey = 'Feed'; RowKey = '{0}-blobs-{1}' -f $Item.CycleId, ([guid]::NewGuid().ToString('N').Substring(0, 12)); CycleId = [string]$Item.CycleId
                StartedUtc   = $Now; FinishedUtc = $Done; DurationSeconds = [Math]::Round(($Done - $Now).TotalSeconds, 1)
                Tenants      = $Tenants.Count; Feeds = 0; Failed = $Failed.Count; Parked = 0; Blobs = $Blobs.Count
                Records      = [int]$Totals.Records; SeenSkipped = [int]$Totals.SeenSkipped; Evaluated = [int]$Totals.Evaluated; Matched = [int]$Totals.Matched; Thresholds = [int]$Totals.Thresholds
            } -Force
        } catch {
            Write-Information "AuditLogFeedBlobsV3: could not record the cycle: $($_.Exception.Message)"
        }
    }
}
