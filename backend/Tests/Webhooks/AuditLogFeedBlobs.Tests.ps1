# Pester tests for the audit log feed's blob pipeline: the round window, listing into AuditLogFeedBlobs, the bounded
# fan-out of batch runs, the batch task and the cursor post-execution.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    function Get-CippTable { param($TableName) @{ TableName = $TableName } }
    function Get-CIPPAzDataTableEntity { param($TableName, $Context, $Filter, $Property) }
    function Add-CIPPAzDataTableEntity { param($TableName, $Context, $Entity, [switch]$Force, $OperationType) }
    function Remove-CIPPAzDataTableEntity { param($TableName, $Context, $Entity, [switch]$Force) }
    function Get-CIPPAuditLogContent { param($Queries, $Blobs, [switch]$ListOnly, $Prefilters, $Seen, $SeenLoader, $MaxConcurrency) }
    function Get-CIPPAuditLogPrefilter { param($TenantFilter) }
    function Get-CippAuditLogNextAttempt { param($Attempts) }
    function New-GraphPOSTRequest { param($type, $uri, $body, $scope, $tenantid, $AsApp, $NoAuthCheck) }
    function Start-CIPPOrchestrator { param($InputObject) }
    function Write-LogMessage { param($API, $tenant, $message, $sev, $LogData) }
    function Get-CIPPAccountMonitorTenant {}
    function Get-CippException { param($Exception) }
    function Test-CIPPAuditLogRules { param($TenantFilter, $Rows, [switch]$EvaluateOnly, [switch]$CallerSweepsCachePartition, $LogType) }
    foreach ($Name in 'Get-CIPPAuditLogFeedWindow', 'Push-AuditLogFeedListV3', 'Push-AuditLogFeedFanOutV3', 'Push-AuditLogFeedBlobsV3', 'Push-AuditLogFeedCursorV3') {
        . (Join-Path $RepoRoot "Modules/CIPPCore/Public/Webhooks/$Name.ps1")
    }

    function ConvertTo-CIPPODataFilterValue { param([string]$Value, $Type) $Value -replace "'", "''" }
    function Get-Minute([datetime]$Time) { $Time = $Time.ToUniversalTime(); [datetime]::new($Time.Year, $Time.Month, $Time.Day, $Time.Hour, $Time.Minute, 0, [System.DateTimeKind]::Utc) }
    function New-Row([string]$Tenant, [datetime]$Created, [string]$Id, [int]$Attempts = 0, $Queued) {
        [pscustomobject]@{ PartitionKey = "id-$Tenant"; RowKey = '{0:D19}${1}' -f $Created.ToUniversalTime().Ticks, $Id; TenantFilter = $Tenant; ContentType = 'Audit.Exchange'; ContentUri = "https://manage.office.com/blob/$Id"; Attempts = $Attempts; LastQueuedUtc = $Queued }
    }
}

Describe 'Get-CIPPAuditLogFeedWindow' {
    BeforeAll { $script:Now = ([datetime]'2026-10-24T12:00:00Z').ToUniversalTime() }

    It 'reads the same window whatever the kind of the time it is given' {
        $Local = Get-CIPPAuditLogFeedWindow -ListFromUtc $script:Now.AddHours(-5) -Now $script:Now.ToLocalTime()
        $Local.Start | Should -Be $script:Now.AddHours(-5)
        $Local.End | Should -Be $script:Now.AddHours(-3)
    }

    It 'ends on a whole minute, so the same range is the same query' {
        $Window = Get-CIPPAuditLogFeedWindow -ListFromUtc $script:Now.AddMinutes(-30) -Now $script:Now.AddSeconds(41)
        $Window.End | Should -Be $script:Now
        $Window.Start | Should -Be $script:Now.AddMinutes(-30)
        (Get-CIPPAuditLogFeedWindow -ListFromUtc $script:Now.AddMinutes(-30) -Now $script:Now.AddSeconds(5)).End | Should -Be $window.End
    }

    It 'starts on a whole minute whatever second the cursor holds' {
        (Get-CIPPAuditLogFeedWindow -ListFromUtc $script:Now.AddMinutes(-30).AddSeconds(17) -Now $script:Now).Start | Should -Be $script:Now.AddMinutes(-30)
    }

    It 'reads the last hour for a new cursor' {
        $Window = Get-CIPPAuditLogFeedWindow -Now $script:Now
        $Window.Start | Should -Be $script:Now.AddMinutes(-60)
        $Window.End | Should -Be $script:Now
    }

    It 'starts from the pinned start, then the listed-through time, then the last end' {
        (Get-CIPPAuditLogFeedWindow -ListFromUtc $script:Now.AddMinutes(-50) -ListedThroughUtc $script:Now.AddMinutes(-20) -LastEndUtc $script:Now.AddMinutes(-40) -Now $script:Now).Start | Should -Be $script:Now.AddMinutes(-50)
        (Get-CIPPAuditLogFeedWindow -ListedThroughUtc $script:Now.AddMinutes(-20) -LastEndUtc $script:Now.AddMinutes(-40) -Now $script:Now).Start | Should -Be $script:Now.AddMinutes(-20)
        (Get-CIPPAuditLogFeedWindow -LastEndUtc $script:Now.AddMinutes(-40) -Now $script:Now).Start | Should -Be $script:Now.AddMinutes(-40)
    }

    It 'reads at most 2 hours from the cursor' {
        $Window = Get-CIPPAuditLogFeedWindow -ListFromUtc $script:Now.AddHours(-5) -Now $script:Now
        $Window.Start | Should -Be $script:Now.AddHours(-5)
        $Window.End | Should -Be $script:Now.AddHours(-3)
        $Window.Skipped | Should -BeNullOrEmpty
    }

    It 'catches up from as far back as 7 days' {
        $Window = Get-CIPPAuditLogFeedWindow -ListFromUtc $script:Now.AddDays(-3) -Now $script:Now
        $Window.Start | Should -Be $script:Now.AddDays(-3)
        $Window.End | Should -Be $script:Now.AddDays(-3).AddHours(2)
        $Window.Skipped | Should -BeNullOrEmpty
    }

    It 'goes no further back than 7 days, and says from where it skipped' {
        $Window = Get-CIPPAuditLogFeedWindow -ListFromUtc $script:Now.AddDays(-9) -Now $script:Now
        $Window.Start | Should -Be $script:Now.AddHours(-167)
        $Window.Skipped | Should -Be $script:Now.AddDays(-9)
    }

    It 'has nothing to read for a cursor already at the last whole minute' {
        Get-CIPPAuditLogFeedWindow -ListFromUtc $script:Now -Now $script:Now.AddSeconds(30) | Should -BeNullOrEmpty
    }
}

Describe 'Push-AuditLogFeedListV3' {
    BeforeEach {
        $script:Writes = [System.Collections.Generic.List[object]]::new()
        Mock Add-CIPPAzDataTableEntity { $script:Writes.Add([pscustomobject]@{ Table = $TableName; Entity = @($Entity); OperationType = $OperationType }) }
        Mock Write-LogMessage {}
        Mock New-GraphPOSTRequest {}
        Mock Get-CippAuditLogNextAttempt { [datetime]'2030-01-01' }
        $script:Pages = { param($Queries) foreach ($Query in $Queries) { [pscustomobject]@{ Kind = 'Listing'; TenantFilter = $Query.TenantFilter; TenantId = $Query.TenantId; ContentType = $Query.ContentType; Complete = $true; Blobs = @([pscustomobject]@{ contentId = "c-$($Query.ContentType)"; contentUri = 'https://manage.office.com/b'; contentCreated = '2026-10-24T10:00:00Z' }); ErrorCode = $null; Error = $null } } }
        Mock Get-CIPPAuditLogContent { $script:Asked = $Queries; & $script:Pages $Queries }
    }

    It 'lists every due feed of the group at once and records one row per blob, keyed to sort oldest first' {
        $Item = [pscustomobject]@{ Tenants = @(
                [pscustomobject]@{ TenantFilter = 'a.com'; TenantId = 'id-a'; ContentTypes = @('Audit.Exchange', 'Audit.AzureActiveDirectory'); Cursors = @{} }
                [pscustomobject]@{ TenantFilter = 'b.com'; TenantId = 'id-b'; ContentTypes = @('Audit.Exchange'); Cursors = @{} }
            ) }
        Push-AuditLogFeedListV3 -Item $Item
        Should -Invoke Get-CIPPAuditLogContent -Times 1 -Exactly -ParameterFilter { $ListOnly -and $MaxConcurrency -eq 20 -and @($Queries).Count -eq 3 }
        $Rows = @($script:Writes.Where({ $_.Table -eq 'AuditLogFeedBlobs' }).Entity)
        $Rows | Should -HaveCount 3
        $Rows[0].RowKey | Should -Be ('{0:D19}$c-Audit.Exchange' -f ([datetime]'2026-10-24T10:00:00Z').ToUniversalTime().Ticks)
        $Rows[0].ContentUri | Should -Be 'https://manage.office.com/b'
        $Rows.Where({ $_.PartitionKey -eq 'id-b' })[0].TenantFilter | Should -Be 'b.com'
        $Cursors = @($script:Writes.Where({ $_.Table -eq 'AuditLogFeedCursor' }).Entity)
        @($Cursors.RowKey | Sort-Object -Unique) | Should -Be @('id-a', 'id-b')
        @($Cursors.PartitionKey | Sort-Object -Unique) | Should -Be @('Audit.AzureActiveDirectory', 'Audit.Exchange')
    }

    It 'reads a tenant''s blob keys once, from its earliest window, however many of its feeds and pages return blobs' {
        $Early = Get-Minute ([datetime]::UtcNow.AddHours(-1.5))
        $script:Pages = { param($Queries) foreach ($Query in $Queries) { foreach ($Page in 1, 2) { [pscustomobject]@{ TenantFilter = $Query.TenantFilter; TenantId = $Query.TenantId; ContentType = $Query.ContentType; Complete = $Page -eq 2; Blobs = @([pscustomobject]@{ contentId = "c-$($Query.ContentType)-$Page"; contentUri = 'https://manage.office.com/b'; contentCreated = '2026-10-24T10:00:00Z' }) } } } }
        Mock Get-CIPPAzDataTableEntity {}
        Push-AuditLogFeedListV3 -Item ([pscustomobject]@{ Tenants = @(
                    [pscustomobject]@{ TenantFilter = 'a.com'; TenantId = 'id-a'; ContentTypes = @('Audit.Exchange', 'Audit.AzureActiveDirectory'); Cursors = @{ 'Audit.AzureActiveDirectory' = @{ ListedThroughUtc = $Early } } }
                    [pscustomobject]@{ TenantFilter = 'b.com'; TenantId = 'id-b'; ContentTypes = @('Audit.Exchange'); Cursors = @{} }
                ) })
        Should -Invoke Get-CIPPAzDataTableEntity -Times 2 -Exactly -ParameterFilter { $TableName -eq 'AuditLogFeedBlobs' }
        Should -Invoke Get-CIPPAzDataTableEntity -Times 1 -Exactly -ParameterFilter { $TableName -eq 'AuditLogFeedBlobs' -and $Filter -eq ("PartitionKey eq 'id-a' and RowKey ge '{0:D19}'" -f $Early.Ticks) }
        @($script:Writes.Where({ $_.Table -eq 'AuditLogFeedBlobs' }).Entity) | Should -HaveCount 6
    }

    It 'reads no blob keys for a listing with no blobs, and still moves the feed on' {
        $script:Pages = { param($Queries) foreach ($Query in $Queries) { [pscustomobject]@{ TenantFilter = $Query.TenantFilter; TenantId = $Query.TenantId; ContentType = $Query.ContentType; Complete = $true; Blobs = @() } } }
        Mock Get-CIPPAzDataTableEntity {}
        Push-AuditLogFeedListV3 -Item ([pscustomobject]@{ Tenants = @([pscustomobject]@{ TenantFilter = 'a.com'; TenantId = 'id-a'; ContentTypes = @('Audit.Exchange', 'Audit.General'); Cursors = @{} }) })
        Should -Invoke Get-CIPPAzDataTableEntity -Times 0 -Exactly
        @($script:Writes.Where({ $_.Table -eq 'AuditLogFeedBlobs' })) | Should -HaveCount 0
        $Cursors = @($script:Writes.Where({ $_.Table -eq 'AuditLogFeedCursor' }).Entity)
        $Cursors | Should -HaveCount 2
        @($Cursors.Where({ $_.ListedThroughUtc })) | Should -HaveCount 2
    }

    It 'skips a blob already on the table, whichever feed of the tenant wrote it' {
        $Key = '{0:D19}$c-Audit.Exchange' -f ([datetime]'2026-10-24T10:00:00Z').ToUniversalTime().Ticks
        Mock Get-CIPPAzDataTableEntity { [pscustomobject]@{ PartitionKey = 'id-a'; RowKey = $Key } }
        Push-AuditLogFeedListV3 -Item ([pscustomobject]@{ Tenants = @([pscustomobject]@{ TenantFilter = 'a.com'; TenantId = 'id-a'; ContentTypes = @('Audit.Exchange', 'Audit.AzureActiveDirectory'); Cursors = @{} }) })
        @($script:Writes.Where({ $_.Table -eq 'AuditLogFeedBlobs' }).Entity.RowKey) | Should -Be @('{0:D19}$c-Audit.AzureActiveDirectory' -f ([datetime]'2026-10-24T10:00:00Z').ToUniversalTime().Ticks)
    }

    It 'lists from ListedThroughUtc and moves it to the end of the window once the listing is complete' {
        $Listed = Get-Minute ([datetime]::UtcNow.AddHours(-2))
        Push-AuditLogFeedListV3 -Item ([pscustomobject]@{ Tenants = @([pscustomobject]@{ TenantFilter = 'a.com'; TenantId = 'id-a'; ContentTypes = @('Audit.Exchange'); Cursors = @{ 'Audit.Exchange' = @{ LastEndUtc = [datetime]::UtcNow.AddHours(-5); ListedThroughUtc = $Listed } } }) })
        $script:Asked[0].StartTime | Should -Be $Listed
        $Cursor = @($script:Writes.Where({ $_.Table -eq 'AuditLogFeedCursor' }).Entity)[0]
        $Cursor.ListedThroughUtc | Should -Be $script:Asked[0].EndTime
        $Cursor.Attempts | Should -Be 0
    }

    It 'keeps ListedThroughUtc on a listing that fails or stops part way, and backs off' {
        $script:Pages = { param($Queries) [pscustomobject]@{ Kind = 'Listing'; TenantFilter = 'a.com'; TenantId = 'id-a'; ContentType = 'Audit.Exchange'; Complete = $true; Blobs = @(); ErrorCode = 'AF429'; Error = 'Too many requests' } }
        Push-AuditLogFeedListV3 -Item ([pscustomobject]@{ Tenants = @([pscustomobject]@{ TenantFilter = 'a.com'; TenantId = 'id-a'; ContentTypes = @('Audit.Exchange'); Cursors = @{} }) })
        $Cursor = @($script:Writes.Where({ $_.Table -eq 'AuditLogFeedCursor' }).Entity)[0]
        $Cursor.Keys | Should -Not -Contain 'ListedThroughUtc'
        $Cursor.LastErrorCode | Should -Be 'AF429'
        $Cursor.NextAttemptUtc | Should -Be ([datetime]'2030-01-01')
    }

    It 'reads the cursors of a payload as the orchestrator delivers it, deserialised from JSON' {
        $script:Pages = { param($Queries) [pscustomobject]@{ Kind = 'Listing'; TenantFilter = 'a.com'; TenantId = 'id-a'; ContentType = 'Audit.Exchange'; Complete = $true; Blobs = @(); ErrorCode = 'AF429'; Error = 'Too many requests' } }
        $Listed = Get-Minute ([datetime]::UtcNow.AddHours(-2))
        $Item = [pscustomobject]@{ Tenants = @([pscustomobject]@{ TenantFilter = 'a.com'; TenantId = 'id-a'; ContentTypes = @('Audit.Exchange'); Cursors = @{ 'Audit.Exchange' = @{ ListedThroughUtc = $Listed.ToString('o'); Attempts = 2; LastErrorCode = 'AF429' } } }) } | ConvertTo-Json -Depth 6 | ConvertFrom-Json
        Push-AuditLogFeedListV3 -Item $Item
        ([datetimeoffset]$script:Asked[0].StartTime).UtcDateTime | Should -Be $Listed
        @($script:Writes.Where({ $_.Table -eq 'AuditLogFeedCursor' }).Entity)[0].Attempts | Should -Be 3
    }

    It 'starts a missing subscription and moves on' {
        $script:Pages = { param($Queries) [pscustomobject]@{ Kind = 'Listing'; TenantFilter = 'a.com'; TenantId = 'id-a'; ContentType = 'Audit.Exchange'; Complete = $true; Blobs = @(); ErrorCode = 'AF20022'; Error = 'No subscription' } }
        Push-AuditLogFeedListV3 -Item ([pscustomobject]@{ Tenants = @([pscustomobject]@{ TenantFilter = 'a.com'; TenantId = 'id-a'; ContentTypes = @('Audit.Exchange'); Cursors = @{} }) })
        Should -Invoke New-GraphPOSTRequest -Times 1 -Exactly -ParameterFilter { $uri -like '*subscriptions/start?contentType=Audit.Exchange*' -and $AsApp -ne $true }
        @($script:Writes.Where({ $_.Table -eq 'AuditLogFeedCursor' }).Entity)[0].ListedThroughUtc | Should -Not -BeNullOrEmpty
    }

    It 'says the permission is missing when the API answers AF10001' {
        $script:Pages = { param($Queries) [pscustomobject]@{ Kind = 'Listing'; TenantFilter = 'a.com'; TenantId = 'id-a'; ContentType = 'Audit.Exchange'; Complete = $true; Blobs = @(); StatusCode = 401; ErrorCode = 'AF10001'; Error = 'The permission set () sent in the request does not include the expected permission.' } }
        Push-AuditLogFeedListV3 -Item ([pscustomobject]@{ Tenants = @([pscustomobject]@{ TenantFilter = 'a.com'; TenantId = 'id-a'; ContentTypes = @('Audit.Exchange'); Cursors = @{} }) })
        $Cursor = @($script:Writes.Where({ $_.Table -eq 'AuditLogFeedCursor' }).Entity)[0]
        $Cursor.LastErrorCode | Should -Be 'MissingPermission'
        $Cursor.LastError | Should -BeLike '*ActivityFeed.Read*'
        $Cursor.Attempts | Should -Be 1
    }

    It 'parks a tenant with no audit log for a day' {
        $script:Pages = { param($Queries) [pscustomobject]@{ Kind = 'Listing'; TenantFilter = 'a.com'; TenantId = 'id-a'; ContentType = 'Audit.Exchange'; Complete = $true; Blobs = @(); ErrorCode = 'Token'; Error = 'AADSTS500014: disabled' } }
        Push-AuditLogFeedListV3 -Item ([pscustomobject]@{ Tenants = @([pscustomobject]@{ TenantFilter = 'a.com'; TenantId = 'id-a'; ContentTypes = @('Audit.Exchange'); Cursors = @{} }) })
        $Cursor = @($script:Writes.Where({ $_.Table -eq 'AuditLogFeedCursor' }).Entity)[0]
        $Cursor.LastErrorCode | Should -Be 'NoAuditLog'
        $Cursor.NextAttemptUtc | Should -BeGreaterThan ([datetime]::UtcNow.AddHours(23))
    }
}

Describe 'Push-AuditLogFeedFanOutV3' {
    BeforeEach {
        $script:Rows = @()
        $script:Started = [System.Collections.Generic.List[object]]::new()
        $script:Writes = [System.Collections.Generic.List[object]]::new()
        $script:Removed = [System.Collections.Generic.List[object]]::new()
        Mock Get-CIPPAzDataTableEntity { $script:Rows }
        Mock Add-CIPPAzDataTableEntity { $script:Writes.Add(@($Entity)) }
        Mock Remove-CIPPAzDataTableEntity { $script:Removed.Add(@($Entity)) }
        Mock Start-CIPPOrchestrator { $script:Started.Add($InputObject) }
        Mock Write-LogMessage {}
        Mock Push-AuditLogFeedCursorV3 {}
        $script:Start = [datetime]::UtcNow.AddMinutes(-1)
        $script:Params = @{ CycleId = 'c1'; CycleStartUtc = $script:Start.ToString('o'); Run = 0 }
    }

    It 'queues every due row in one run, in tasks of at most 128 rows, oldest first, counting an attempt on each' {
        $Base = [datetime]'2026-10-24T08:00:00Z'
        $script:Rows = @(foreach ($n in 1..6000) { New-Row -Tenant ('t{0:D2}.com' -f ($n % 7)) -Created $Base.AddSeconds($n) -Id "b$n" })
        Push-AuditLogFeedFanOutV3 -Item @{ Parameters = $script:Params }
        $Run = $script:Started[0]
        $Run.OrchestratorName | Should -Be 'AuditLogFeedBlobsV3'
        # each of the 7 tenants holds 857 or 858 rows, cut into 128s
        $Run.Batch | Should -HaveCount 49
        @($Run.Batch.ForEach({ @($_.Tenants.Blobs).Count })) | Should -Not -Contain 129
        (@($Run.Batch.ForEach({ @($_.Tenants.Blobs).Count })) | Measure-Object -Sum).Sum | Should -Be 6000
        @($Run.Batch[0].Tenants.Blobs).Count | Should -Be 128
        $Run.Batch[0].Tenants[0].TenantFilter | Should -Be 't00.com'
        $Run.PostExecution.FunctionName | Should -Be 'AuditLogFeedCursorV3'
        $Run.PostExecution.Parameters.Run | Should -Be 1
        $Marked = @($script:Writes | ForEach-Object { $_ })
        $Marked | Should -HaveCount 6000
        $Marked[0].Attempts | Should -Be 1
        $Marked[0].LastQueuedUtc | Should -Not -BeNullOrEmpty
        # A task's payload stays well inside the orchestrator's 64 KB.
        ([System.Text.Encoding]::UTF8.GetByteCount((ConvertTo-Json -InputObject $Run.Batch[0] -Depth 6 -Compress))) | Should -BeLessThan 45KB
    }

    It 'names a later run of the cycle into the family and skips rows already queued this cycle' {
        $script:Params.Run = 2
        $script:Rows = @(
            New-Row -Tenant 'a.com' -Created ([datetime]'2026-10-24T08:00:00Z') -Id 'queued' -Attempts 1 -Queued ([datetime]::UtcNow)
            New-Row -Tenant 'a.com' -Created ([datetime]'2026-10-24T08:00:01Z') -Id 'fresh'
            New-Row -Tenant 'a.com' -Created ([datetime]'2026-10-24T08:00:02Z') -Id 'earlier-cycle' -Attempts 1 -Queued ($script:Start.AddMinutes(-15))
        )
        Push-AuditLogFeedFanOutV3 -Item @{ Parameters = $script:Params }
        $Run = $script:Started[0]
        $Run.OrchestratorName | Should -Match '^AuditLogFeedBlobsV3-[0-9a-f-]{36}$'
        $Run.AllowCollision | Should -BeTrue
        @($Run.Batch[0].Tenants.Blobs.RowKey | ForEach-Object { ($_ -split '\$', 2)[1] }) | Should -Be @('fresh', 'earlier-cycle')
    }

    It 'drops a row queued 5 times with an error, and moves the cursors when nothing is left to queue' {
        $script:Rows = @(New-Row -Tenant 'a.com' -Created ([datetime]'2026-10-24T08:00:00Z') -Id 'bad' -Attempts 5)
        Push-AuditLogFeedFanOutV3 -Item @{ Parameters = $script:Params }
        $script:Started | Should -HaveCount 0
        @($script:Removed[0]).Count | Should -Be 1
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Error' -and $tenant -eq 'a.com' }
        Should -Invoke Push-AuditLogFeedCursorV3 -Times 1 -Exactly -ParameterFilter { -not $Item.Parameters.Run }
    }

    It 'leaves the cursors to the blob run post-exec that called it when a later run has nothing to queue' {
        $script:Params.Run = 1
        $script:Rows = @(New-Row -Tenant 'a.com' -Created ([datetime]'2026-10-24T08:00:00Z') -Id 'queued' -Attempts 1 -Queued ([datetime]::UtcNow))
        Push-AuditLogFeedFanOutV3 -Item @{ Parameters = $script:Params }
        $script:Started | Should -HaveCount 0
        Should -Invoke Push-AuditLogFeedCursorV3 -Times 0 -Exactly
    }

    It 'moves the cursors again after a later run drops a row' {
        $script:Params.Run = 1
        $script:Rows = @(New-Row -Tenant 'a.com' -Created ([datetime]'2026-10-24T08:00:00Z') -Id 'bad' -Attempts 5)
        Push-AuditLogFeedFanOutV3 -Item @{ Parameters = $script:Params }
        Should -Invoke Push-AuditLogFeedCursorV3 -Times 1 -Exactly
    }
}

Describe 'Push-AuditLogFeedBlobsV3' {
    BeforeEach {
        $script:Writes = [System.Collections.Generic.List[object]]::new()
        $script:Removed = [System.Collections.Generic.List[object]]::new()
        Mock Add-CIPPAzDataTableEntity { $script:Writes.Add([pscustomobject]@{ Table = $TableName; Entity = @($Entity); OperationType = $OperationType }) }
        Mock Remove-CIPPAzDataTableEntity { $script:Removed.Add(@($Entity)) }
        Mock Get-CIPPAuditLogPrefilter { [pscustomobject]@{ Tenant = $TenantFilter; Index = @([pscustomobject]@{ Literals = [System.Collections.Generic.HashSet[string]]::new(); Patterns = @([System.Management.Automation.WildcardPattern]::new('*')) }); Route = [System.Collections.Generic.Dictionary[string, object]]::new() } }
        Mock Test-CIPPAuditLogRules { [pscustomobject]@{ Error = $(if ($TenantFilter -eq 'bad.com') { 'engine failed' }); MatchedLogs = @($Rows).Count; AlertMs = 0 } }
        Mock Get-CIPPAuditLogContent {
            $script:PrefilterTenant = $Prefilters['id-a'].Tenant
            $Last = @{}; foreach ($B in $Blobs) { $Last[[string]$B.TenantId] = $B.RowKey }
            foreach ($Blob in $Blobs) {
                if ($SeenLoader -and -not $Seen.ContainsKey([string]$Blob.TenantId)) { $Seen[[string]$Blob.TenantId] = & $SeenLoader ([string]$Blob.TenantId) }
                $Error = if ($Blob.RowKey -eq 'r-404') { 'Not found' }
                [pscustomobject]@{ Kind = 'Blob'; TenantId = $Blob.TenantId; Blob = $Blob; Skipped = $false; RecordCount = 1; Records = @([pscustomobject]@{ Id = $Blob.RowKey }); ParseMs = 0; Error = $Error; ErrorCode = $null; TenantDone = $Last[[string]$Blob.TenantId] -eq $Blob.RowKey }
            }
        }
    }

    It 'downloads the batch 16 at a time with each tenant''s prefilter, marks finished rows done and keeps failed ones with the error' {
        $Item = [pscustomobject]@{ CycleId = 'c1'; Tenants = @(
                [pscustomobject]@{ TenantFilter = 'a.com'; TenantId = 'id-a'; Blobs = @([pscustomobject]@{ RowKey = 'r-1'; ContentType = 'Audit.Exchange'; contentUri = 'u1' }, [pscustomobject]@{ RowKey = 'r-404'; ContentType = 'Audit.Exchange'; contentUri = 'u2' }) }
                [pscustomobject]@{ TenantFilter = 'bad.com'; TenantId = 'id-bad'; Blobs = @([pscustomobject]@{ RowKey = 'r-3'; ContentType = 'Audit.Exchange'; contentUri = 'u3' }) }
            ) }
        Push-AuditLogFeedBlobsV3 -Item $Item
        Should -Invoke Get-CIPPAuditLogContent -Times 1 -Exactly -ParameterFilter { $MaxConcurrency -eq 16 -and @($Blobs).Count -eq 3 }
        # a tenant's prefilter is dropped once its last blob is in, so it is checked as the reader got it
        $script:PrefilterTenant | Should -Be 'a.com'
        # A finished row stays, marked done, until its feed's listing start passes the blob.
        $Finished = @($script:Writes.Where({ $_.Table -eq 'AuditLogFeedBlobs' -and $_.Entity[0].Done -eq $true }).Entity)
        @($Finished.RowKey) | Should -Be @('r-1')
        $script:Removed | Should -HaveCount 0
        $Failed = @($script:Writes.Where({ $_.Table -eq 'AuditLogFeedBlobs' -and $_.Entity[0].LastError }).Entity)
        @($Failed.RowKey) | Should -Be @('r-404', 'r-3')
        $Failed[1].LastError | Should -Be 'engine failed'
        $Cycle = @($script:Writes.Where({ $_.Table -eq 'AuditLogFeedCycles' }).Entity)[0]
        $Cycle.Blobs | Should -Be 3
        $Cycle.Failed | Should -Be 2
    }
}

Describe 'Push-AuditLogFeedCursorV3' {
    BeforeEach {
        $script:Writes = [System.Collections.Generic.List[object]]::new()
        $script:Pending = @()
        $script:Cursors = @()
        $script:Expired = @()
        Mock Get-CIPPAzDataTableEntity { switch ($TableName) { 'AuditLogFeedBlobs' { $script:Pending } 'AuditLogFeedThresholds' { $script:Expired } default { $script:Cursors } } }
        Mock Add-CIPPAzDataTableEntity { $script:Writes.Add(@($Entity)) }
        Mock Remove-CIPPAzDataTableEntity {}
        Mock Push-AuditLogFeedFanOutV3 {}
    }

    It 'moves each feed to just before its oldest pending blob, or to where it was listed through' {
        $Listed = [datetime]'2026-10-24T11:00:00Z'
        $script:Cursors = @(
            [pscustomobject]@{ PartitionKey = 'Audit.Exchange'; RowKey = 'id-a.com'; ListedThroughUtc = $Listed; LastEndUtc = [datetime]'2026-10-24T08:00:00Z' }
            [pscustomobject]@{ PartitionKey = 'Audit.Exchange'; RowKey = 'id-b.com'; ListedThroughUtc = $Listed; LastEndUtc = [datetime]'2026-10-24T08:00:00Z' }
            [pscustomobject]@{ PartitionKey = 'Audit.Exchange'; RowKey = 'id-c.com'; LastEndUtc = [datetime]'2026-10-24T08:00:00Z' }
        )
        $script:Pending = @(
            New-Row -Tenant 'a.com' -Created ([datetime]'2026-10-24T09:30:00Z') -Id 'later'
            New-Row -Tenant 'a.com' -Created ([datetime]'2026-10-24T09:00:00Z') -Id 'oldest'
        )
        Push-AuditLogFeedCursorV3 -Item @{ Parameters = @{ CycleId = 'c1' } }
        $Updates = @($script:Writes[0])
        $Updates | Should -HaveCount 2
        $Updates.Where({ $_.RowKey -eq 'id-a.com' })[0].LastEndUtc | Should -Be ([datetime]'2026-10-24T08:59:59Z').ToUniversalTime()
        $Updates.Where({ $_.RowKey -eq 'id-a.com' })[0].LastEndUtc.Kind | Should -Be 'Utc'
        $Updates.Where({ $_.RowKey -eq 'id-b.com' })[0].LastEndUtc | Should -Be $Listed.ToUniversalTime()
        Should -Invoke Push-AuditLogFeedFanOutV3 -Times 0 -Exactly
    }

    It 'removes threshold rows once they are older than the feed reads back plus the longest window (169 hours)' {
        $script:Expired = @([pscustomobject]@{ PartitionKey = 'id-a'; RowKey = 'rule-1|bob|2026-10-24T17:0|r1' })
        Push-AuditLogFeedCursorV3 -Item @{ Parameters = @{ CycleId = 'c1' } }
        Should -Invoke Get-CIPPAzDataTableEntity -ParameterFilter {
            $Cut = [regex]::Match([string]$Filter, "^Timestamp lt datetime'([^']+)'").Groups[1].Value
            $TableName -eq 'AuditLogFeedThresholds' -and $Cut -and [math]::Abs(([datetime]::UtcNow - ([datetimeoffset]$Cut).UtcDateTime).TotalHours - 169) -lt 0.1
        } -Times 1 -Exactly
        Should -Invoke Remove-CIPPAzDataTableEntity -ParameterFilter { $TableName -eq 'AuditLogFeedThresholds' -and @($Entity).Count -eq 1 } -Times 1 -Exactly
    }

    It 'drops finished blob rows from before every feed''s listing start and keeps the rest, without logging an error' {
        Mock Write-LogMessage {}
        $script:Cursors = @([pscustomobject]@{ PartitionKey = 'Audit.Exchange'; RowKey = 'id-a.com'; ListedThroughUtc = [datetime]'2026-10-24T11:00:00Z'; ListFromUtc = [datetime]'2026-10-24T10:00:00Z' })
        $Old = New-Row -Tenant 'a.com' -Created ([datetime]'2026-10-24T09:00:00Z') -Id 'old'
        $Recent = New-Row -Tenant 'a.com' -Created ([datetime]'2026-10-24T10:30:00Z') -Id 'recent'
        $Pending = New-Row -Tenant 'a.com' -Created ([datetime]'2026-10-24T09:10:00Z') -Id 'pending'
        foreach ($Row in $Old, $Recent) { $Row | Add-Member -NotePropertyName Done -NotePropertyValue $true }
        $script:Pending = @($Old, $Recent, $Pending)
        Push-AuditLogFeedCursorV3 -Item @{ Parameters = @{ CycleId = 'c1' } }
        Should -Invoke Write-LogMessage -Times 0 -Exactly
        Should -Invoke Remove-CIPPAzDataTableEntity -ParameterFilter { $TableName -eq 'AuditLogFeedBlobs' -and @($Entity).Count -eq 1 -and $Entity[0].RowKey -eq $Old.RowKey } -Times 1 -Exactly
    }

    It 'finishes in seconds for thousands of cursors, as it must for an instance of a thousand tenants' {
        $Listed = [datetime]'2026-10-24T11:00:00Z'
        $script:Cursors = @(foreach ($i in 0..3999) { [pscustomobject]@{ PartitionKey = 'Audit.Exchange'; RowKey = "t$i.example"; ListedThroughUtc = $Listed; LastEndUtc = [datetime]'2026-10-24T08:00:00Z'; ListFromUtc = [datetime]'2026-10-24T09:00:00Z' } })
        $Elapsed = Measure-Command { Push-AuditLogFeedCursorV3 -Item @{ Parameters = @{ CycleId = 'c1' } } }
        @($script:Writes[0]) | Should -HaveCount 4000
        # Looking each cursor up in the list of updates by scanning it took 16 s for 4000; a lookup table takes well under one.
        $Elapsed.TotalSeconds | Should -BeLessThan 5
    }

    It 'queues the cycle''s next run after a blob run' {
        Push-AuditLogFeedCursorV3 -Item @{ Parameters = @{ CycleId = 'c1'; CycleStartUtc = 'x'; Run = 1 } }
        Should -Invoke Push-AuditLogFeedFanOutV3 -Times 1 -Exactly -ParameterFilter { $Item.Parameters.Run -eq 1 }
    }
}
