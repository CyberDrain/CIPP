# Pester tests for the record-level dedupe of the audit log feed: Microsoft's blobs of one stream repeat the records of the
# blobs before them, so each record is worked on and counted the first time it is seen (AuditLogFeedSeen).

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    Add-Type -Path (Join-Path $RepoRoot 'Shared/CIPPSharp/bin/CIPPSharp.dll')
    function Get-CippTable { param($TableName) @{ TableName = $TableName } }
    function Get-CIPPAzDataTableEntity { param($TableName, $Context, $Filter, $Property) }
    function ConvertTo-CIPPODataFilterValue { param($Value, $Type) [string]$Value }
    function Add-CIPPAzDataTableEntity { param($TableName, $Context, $Entity, [switch]$Force, $OperationType) }
    function Update-CIPPAzDataTableEntity { param($TableName, $Context, $Entity, $OperationType, [switch]$Force) }
    function Remove-CIPPAzDataTableEntity { param($TableName, $Context, $Entity, [switch]$Force) }
    function Get-CIPPAuditLogContent { param($Queries, $Blobs, [switch]$ListOnly, $Prefilters, $Seen, $SeenLoader, $MaxConcurrency) }
    function Get-CIPPAuditLogPrefilter { param($TenantFilter, [switch]$Monitor) }
    function Get-CIPPAccountMonitorTenant { }
    function Invoke-CIPPAccountMonitorCheck { param($TenantFilter, $CustomerId, $Records, $Settings) }
    function Update-CIPPAccountMonitorDetection { param($TenantFilter, $CustomerId, $Hits, $Settings) }
    function Test-CIPPAuditLogRules { param($TenantFilter, $Rows, [switch]$EvaluateOnly, [switch]$CallerSweepsCachePartition, $LogType) }
    function Invoke-CippWebhookProcessing { param($TenantFilter, $Data, $CIPPURL, $AlertComment, $PendingAuditLogWrites) }
    function Write-LogMessage { param($API, $tenant, $message, $sev, $LogData, $headers) }
    function Get-CippException { param($Exception) @{} }
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Webhooks/Select-CIPPAuditLogCandidate.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Webhooks/Push-AuditLogFeedBlobsV3.ps1')

    $script:Fields = [string[]]@('Operation', 'ClientIP', 'UserId', 'CreationTime', 'Id')
    # Ids as Microsoft writes them; the dedupe key is the first 18 characters.
    function New-Id([int]$N) { '{0:x8}-0000-4000-8000-{1:x12}' -f $N, $N }
    function New-Key([int]$N) { (New-Id $N).Substring(0, 18) }
    # A blob's records: @( @(id number, operation, user, 'HH:mm:ss') ... ) on 2026-10-24.
    function New-BlobJson([object[]]$Rows) {
        ConvertTo-Json -Compress -Depth 4 -InputObject @(foreach ($R in $Rows) { [ordered]@{ Id = (New-Id $R[0]); Operation = $R[1]; UserId = $R[2]; CreationTime = "2026-10-24T$($R[3])"; Workload = 'SharePoint'; RecordType = 6 } })
    }
    function New-Task([string[]]$RowKeys, [string]$TenantId = 'id-a', [string]$TenantFilter = 'a.com', [string]$ContentType = 'Audit.SharePoint') {
        [pscustomobject]@{ Tenants = @([pscustomobject]@{ TenantFilter = $TenantFilter; TenantId = $TenantId; Blobs = @(foreach ($Key in $RowKeys) { [pscustomobject]@{ RowKey = $Key; ContentType = $ContentType; contentUri = "u-$Key" } }) }) }
    }
}

Describe 'Select-CIPPAuditLogCandidate with seen records' {
    BeforeEach {
        $script:Json = New-BlobJson @(@(1, 'FileRecycled', 'a@x', '17:01:00'), @(2, 'FileRecycled', 'a@x', '17:02:00'), @(3, 'FileAccessed', 'a@x', '17:03:00'))
        $script:Index = [CIPP.CippJson]::IndexRecords($script:Json, $script:Fields)
    }

    It 'leaves out the kept records already seen from an index, and counts them' {
        $Seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        [void]$Seen.Add((New-Key 1))
        $Skipped = 0
        $Out = @(Select-CIPPAuditLogCandidate -Prefilter $null -Index $script:Index -SeenRecords $Seen -SkippedSeen ([ref]$Skipped))
        @($Out.Id) | Should -Be @((New-Id 2), (New-Id 3))
        $Skipped | Should -Be 1
    }

    It 'keeps everything when nothing was seen, and records without an Id are never seen' {
        $Seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        $Skipped = 0
        @(Select-CIPPAuditLogCandidate -Prefilter $null -Index $script:Index -SeenRecords $Seen -SkippedSeen ([ref]$Skipped)).Count | Should -Be 3
        $Skipped | Should -Be 0
        $NoId = [CIPP.CippJson]::IndexRecords('[{"Operation":"FileRecycled","UserId":"a@x","CreationTime":"2026-10-24T17:01:00"}]', $script:Fields)
        [void]$Seen.Add('')
        @(Select-CIPPAuditLogCandidate -Prefilter $null -Index $NoId -SeenRecords $Seen).Count | Should -Be 1
    }

    It 'reads a blob of one record, whose id column is a single id' {
        $One = [CIPP.CippJson]::IndexRecords((New-BlobJson @(, @(4, 'FileRecycled', 'a@x', '17:04:00'))), $script:Fields)
        $Seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        @(Select-CIPPAuditLogCandidate -Prefilter $null -Index $One -SeenRecords $Seen).Id | Should -Be (New-Id 4)
        [void]$Seen.Add((New-Key 4))
        @(Select-CIPPAuditLogCandidate -Prefilter $null -Index $One -SeenRecords $Seen) | Should -HaveCount 0
    }

    It 'matches the ids case-insensitively and by their first 18 characters only' {
        $Seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        [void]$Seen.Add((New-Key 2).ToUpperInvariant())
        @(Select-CIPPAuditLogCandidate -Prefilter $null -Index $script:Index -SeenRecords $Seen).Count | Should -Be 2
    }

    It 'leaves out seen records from built records too' {
        $Seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        [void]$Seen.Add((New-Key 3))
        $Skipped = 0
        $Out = @(Select-CIPPAuditLogCandidate -Prefilter $null -Records @([CIPP.CippJson]::ConvertFromJson($script:Json)) -SeenRecords $Seen -SkippedSeen ([ref]$Skipped))
        @($Out.Id) | Should -Be @((New-Id 1), (New-Id 2))
        $Skipped | Should -Be 1
    }

    It 'changes nothing for a caller that passes no seen set' {
        @(Select-CIPPAuditLogCandidate -Prefilter $null -Index $script:Index).Count | Should -Be 3
    }
}

Describe 'Push-AuditLogFeedBlobsV3 with cumulative blobs' {
    BeforeEach {
        $script:Sent = [System.Collections.Generic.List[object]]::new()
        $script:Written = [System.Collections.Generic.List[object]]::new()
        $script:CountWrites = [System.Collections.Generic.List[object]]::new()
        $script:SeenFilters = [System.Collections.Generic.List[string]]::new()
        $script:Judged = [System.Collections.Generic.List[object]]::new()
        $script:StoredSeen = @()
        $script:Ops = [string[]]@('FileRecycled')
        $script:Count = 5
        $script:Rule = [pscustomobject]@{ RuleId = 'rule-1'; Actions = '[{"value":"generatePSA"}]'; AlertComment = 'Mass deletion'; CustomSubject = ''; PsaTicketPriority = ''; BecActions = '[]' }
        $script:AlertFails = @()
        $script:Store = @{}
        Mock Get-CIPPAuditLogPrefilter { [pscustomobject]@{ Thresholds = @([pscustomobject]@{ Rule = $script:Rule; Operations = $script:Ops; Count = $script:Count; Minutes = 20 }); Index = @([pscustomobject]@{ Literals = [System.Collections.Generic.HashSet[string]]::new([string[]]@('FileRecycled')); Patterns = @(); Monitor = $false }); Route = [System.Collections.Generic.Dictionary[string, object]]::new(); Needles = @() } }
        Mock Get-CIPPAccountMonitorTenant {}
        Mock Get-CIPPAzDataTableEntity { [pscustomobject]@{ Value = 'cipp.example' } }
        Mock Get-CIPPAzDataTableEntity -ParameterFilter { $TableName -eq 'AuditLogFeedSeen' } { $script:SeenFilters.Add([string]$Filter); $script:StoredSeen }
        Mock Get-CIPPAzDataTableEntity -ParameterFilter { $TableName -eq 'AuditLogFeedThresholds' } {
            $Pk = [regex]::Match($Filter, "PartitionKey eq '([^']*)'").Groups[1].Value
            $Eq = [regex]::Match($Filter, "RowKey eq '([^']*)'")
            if ($Eq.Success) { $Row = $script:Store["$Pk`n$($Eq.Groups[1].Value)"]; if ($Row) { [pscustomobject]$Row }; return }
            $Ge = [regex]::Match($Filter, "RowKey ge '([^']*)'").Groups[1].Value
            $Lt = [regex]::Match($Filter, "RowKey lt '([^']*)'").Groups[1].Value
            foreach ($Row in $script:Store.Values) { if ($Row.PartitionKey -eq $Pk -and [string]::CompareOrdinal($Row.RowKey, $Ge) -ge 0 -and [string]::CompareOrdinal($Row.RowKey, $Lt) -lt 0) { [pscustomobject]$Row } }
        }
        Mock Add-CIPPAzDataTableEntity {}
        Mock Add-CIPPAzDataTableEntity -ParameterFilter { $TableName -eq 'AuditLogFeedSeen' } { foreach ($Row in @($Entity)) { $script:Written.Add($Row) } }
        Mock Add-CIPPAzDataTableEntity -ParameterFilter { $TableName -eq 'AuditLogFeedThresholds' } {
            foreach ($Row in @($Entity)) {
                $Copy = @{} + $Row; $Copy.ETag = [guid]::NewGuid().ToString(); $script:Store["$($Row.PartitionKey)`n$($Row.RowKey)"] = $Copy
                if ($Row.Counts) { $script:CountWrites.Add($Row) }
            }
        }
        Mock Update-CIPPAzDataTableEntity {}
        Mock Remove-CIPPAzDataTableEntity {}
        Mock Invoke-CippWebhookProcessing { $script:Sent.Add($Data); $PendingAuditLogWrites.Add(@{ PartitionKey = $TenantFilter; RowKey = $Data.Id }) }
        Mock Test-CIPPAuditLogRules {
            foreach ($Row in $Rows) { $script:Judged.Add($Row) }
            if ($script:AlertFails -contains 'fail') { return [pscustomobject]@{ Error = 'engine failed' } }
            [pscustomobject]@{ MatchedLogs = @($Rows).Count }
        }
        # Each blob as Get-CIPPAuditLogContent hands it over: the records its seen filter keeps and the index its counts come from.
        Mock Get-CIPPAuditLogContent {
            $Last = @{}; foreach ($B in $Blobs) { $Last[[string]$B.TenantId] = $B.RowKey }
            foreach ($Blob in $Blobs) {
                $Json = $script:BlobJson[$Blob.RowKey]
                $Index = [CIPP.CippJson]::IndexRecords($Json, $script:Fields)
                $Skipped = 0
                # As the real one does: a tenant's seen set is read when its first blob is parsed.
                if ($SeenLoader -and -not $Seen.ContainsKey([string]$Blob.TenantId)) { $Seen[[string]$Blob.TenantId] = & $SeenLoader ([string]$Blob.TenantId) }
                $Records = @(Select-CIPPAuditLogCandidate -Prefilter $null -Index $Index -SeenRecords $Seen[[string]$Blob.TenantId] -SkippedSeen ([ref]$Skipped))
                $At = $Index.IndicesWhere(0, $script:Ops)
                [pscustomobject]@{ Kind = 'Blob'; TenantId = $Blob.TenantId; Blob = $Blob; RecordCount = $Index.Count; Records = $Records; SeenSkipped = $Skipped; ParseMs = 0; Error = $null; TenantDone = $Last[[string]$Blob.TenantId] -eq $Blob.RowKey; Skipped = $false
                    Counts = @(if ($At.Length) { [pscustomobject]@{ Threshold = 0; Indices = $At; Index = $Index } })
                }
            }
        }
        # Three snapshots of one stream, each holding all the records of the one before it.
        $script:BlobJson = @{
            c1 = New-BlobJson @(@(1, 'FileRecycled', 'bob@a.com', '17:01:00'), @(2, 'FileRecycled', 'bob@a.com', '17:02:00'))
            c2 = New-BlobJson @(@(1, 'FileRecycled', 'bob@a.com', '17:01:00'), @(2, 'FileRecycled', 'bob@a.com', '17:02:00'), @(3, 'FileRecycled', 'bob@a.com', '17:03:00'))
            c3 = New-BlobJson @(@(1, 'FileRecycled', 'bob@a.com', '17:01:00'), @(2, 'FileRecycled', 'bob@a.com', '17:02:00'), @(3, 'FileRecycled', 'bob@a.com', '17:03:00'), @(4, 'FileRecycled', 'bob@a.com', '17:04:00'))
            c4 = New-BlobJson @(@(1, 'FileRecycled', 'bob@a.com', '17:01:00'), @(2, 'FileRecycled', 'bob@a.com', '17:02:00'), @(3, 'FileRecycled', 'bob@a.com', '17:03:00'), @(4, 'FileRecycled', 'bob@a.com', '17:04:00'), @(5, 'FileRecycled', 'bob@a.com', '17:05:00'))
        }
    }

    It 'works on each record once and counts it once, however many blobs repeat it' {
        Push-AuditLogFeedBlobsV3 -Item (New-Task 'c1', 'c2', 'c3')
        # 4 distinct records, so the count stays under 5; summing the blobs' counts would make it 2 + 3 + 4 = 9 and alert.
        $script:Sent | Should -HaveCount 0
        $Total = 0
        foreach ($Row in $script:CountWrites) { foreach ($Value in ([CIPP.CippJson]::ConvertFromJson($Row.Counts)).PSObject.Properties.Value) { $Total += [int]$Value } }
        $Total | Should -Be 4
        @($script:Judged.Id | Sort-Object) | Should -Be @((1..4 | ForEach-Object { New-Id $_ }) | Sort-Object)
        $script:Judged | Should -HaveCount 4
    }

    It 'alerts a repeated activity alert when the distinct records reach the count, not before' {
        Push-AuditLogFeedBlobsV3 -Item (New-Task 'c1', 'c2', 'c3', 'c4')
        $script:Sent | Should -HaveCount 1
        $script:Sent[0].Id | Should -BeLike 'threshold-*'
    }

    It 'writes one row per tenant with the ids it consumed, 18 characters each' {
        Push-AuditLogFeedBlobsV3 -Item (New-Task 'c1', 'c2', 'c3')
        $script:Written | Should -HaveCount 1
        $script:Written[0].PartitionKey | Should -Be 'id-a'
        $script:Written[0].RowKey | Should -Match '^\d{19}-[0-9a-f]{8}$'
        @($script:Written[0].Ids -split ' ' | Sort-Object) | Should -Be @((1..4 | ForEach-Object { New-Key $_ }) | Sort-Object)
    }

    It 'reads the last 6 hours of the tenant''s seen ids and skips them' {
        $script:StoredSeen = @([pscustomobject]@{ PartitionKey = 'id-a'; RowKey = '0000000000000000001-abcd1234'; Ids = "$(New-Key 1) $(New-Key 2)" })
        Push-AuditLogFeedBlobsV3 -Item (New-Task 'c2')
        $Match = [regex]::Match($script:SeenFilters[0], "^PartitionKey eq 'id-a' and RowKey ge '(\d{19})'$")
        $Match.Success | Should -BeTrue
        $Cut = [datetime]::new([int64]$Match.Groups[1].Value, [System.DateTimeKind]::Utc)
        ([datetime]::UtcNow - $Cut).TotalHours | Should -BeGreaterThan 5.99
        ([datetime]::UtcNow - $Cut).TotalHours | Should -BeLessThan 6.01
        # Only record 3 is new.
        @($script:Judged.Id) | Should -Be @((New-Id 3))
        $script:Written[0].Ids | Should -Be (New-Key 3)
    }

    It 'counts nothing and raises no error when every record the threshold reads was already seen' {
        Mock Write-Information {}
        $script:StoredSeen = @([pscustomobject]@{ PartitionKey = 'id-a'; RowKey = '0000000000000000001-abcd1234'; Ids = "$(New-Key 1) $(New-Key 2) $(New-Key 3)" })
        Push-AuditLogFeedBlobsV3 -Item (New-Task 'c2')
        Should -Invoke Write-Information -Times 0 -Exactly -ParameterFilter { "$MessageData" -like '*could not count the threshold rules*' }
        $script:CountWrites | Should -HaveCount 0
    }

    It 'writes nothing when every record was already seen' {
        $script:StoredSeen = @([pscustomobject]@{ PartitionKey = 'id-a'; RowKey = '0000000000000000001-abcd1234'; Ids = "$(New-Key 1) $(New-Key 2) $(New-Key 3)" })
        Push-AuditLogFeedBlobsV3 -Item (New-Task 'c2')
        $script:Judged | Should -HaveCount 0
        $script:Written | Should -HaveCount 0
    }

    It 'does not mark the records of a blob the engine failed on, so the next blob works on them again' {
        $script:AlertFails = @('fail')
        Push-AuditLogFeedBlobsV3 -Item (New-Task 'c1', 'c2')
        $script:Written | Should -HaveCount 0
        # Both blobs failed, so the records were each offered twice.
        $script:Judged | Should -HaveCount 5
    }

    It 'leaves a tenant whose Account Monitoring pass failed out of the seen rows, so its records are judged again' {
        Mock Get-CIPPAccountMonitorTenant { [pscustomobject]@{ Tenant = [pscustomobject]@{ customerId = 'id-a' }; Source = 'Tenant'; Settings = [pscustomobject]@{ Paused = $false } } }
        Mock Get-CIPPAuditLogPrefilter { [pscustomobject]@{ Thresholds = @(); Index = @([pscustomobject]@{ Literals = [System.Collections.Generic.HashSet[string]]::new([string[]]@('FileRecycled')); Patterns = @(); Monitor = $true }); Route = [System.Collections.Generic.Dictionary[string, object]]::new(); Needles = @() } }
        Mock Invoke-CIPPAccountMonitorCheck { throw 'monitor down' }
        $script:Ops = [string[]]@('NotCounted')
        Push-AuditLogFeedBlobsV3 -Item (New-Task 'c1' 'id-a' 'a.com' 'Audit.AzureActiveDirectory')
        $script:Written | Should -HaveCount 0
        Should -Invoke Invoke-CIPPAccountMonitorCheck -Times 1 -Exactly
    }

    It 'keeps each tenant''s seen ids apart' {
        $script:StoredSeen = @()
        $Task = New-Task 'c1'
        $Other = New-Task 'c1' 'id-b' 'b.com'
        Push-AuditLogFeedBlobsV3 -Item ([pscustomobject]@{ Tenants = @($Task.Tenants[0], $Other.Tenants[0]) })
        @($script:Written.PartitionKey | Sort-Object) | Should -Be @('id-a', 'id-b')
    }
}

Describe 'Start-TableCleanup and the seen ids' {
    BeforeAll {
        function New-AzDataTableContext { param($ConnectionString) }
        function Get-AzDataTable { param($Context) }
        function Start-CIPPOrchestrator { param($InputObject) }
        . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Entrypoints/Timer Functions/Start-TableCleanup.ps1')
    }

    It 'removes seen-id rows older than 6 hours, and the audit log pipeline does not do it' {
        Mock New-AzDataTableContext {}
        Mock Get-AzDataTable { @() }
        Mock Start-CIPPOrchestrator {}
        Start-TableCleanup
        Should -Invoke Start-CIPPOrchestrator -Times 1 -Exactly -ParameterFilter {
            $Rule = @($InputObject.Batch | Where-Object { $_.TableName -eq 'AuditLogFeedSeen' })
            $Cutoff = (Get-Date).AddHours(-6).ToUniversalTime().ToString('yyyy-MM-ddTHH')
            $Rule.Count -eq 1 -and $Rule[0].DataTableProps.Filter -like "Timestamp lt datetime'$Cutoff*" -and $Rule[0].DataTableProps.Property -contains 'RowKey'
        }
        (Get-Content (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Webhooks/Push-AuditLogFeedCursorV3.ps1') -Raw) | Should -Not -Match 'AuditLogFeedSeen'
    }
}
