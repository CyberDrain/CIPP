function Get-CIPPAuditLogContent {
    <#
    .SYNOPSIS
        Lists and downloads Management Activity API content for any number of tenants and keeps the records rules can match.
    .DESCRIPTION
        Each query is @{ TenantFilter; TenantId; ContentType; StartTime; EndTime }. The range filters on when a blob was
        published (contentCreated), start inclusive and end exclusive, at most 24 hours wide and starting within the last
        7 days. Listings and downloads share one CIPPConcurrentQueue: a blob is requested as soon as the listing page
        naming it returns, and every result is handled as it finishes, so the caller's work on one blob overlaps the
        network time of the rest. Pages are followed through the NextPageUri header.

        Emits, as each completes:
          - Kind 'Listing', once per listing page: TenantFilter, TenantId, ContentType, StartTime, EndTime, Blobs (that
            page's), Complete (true on a query's last page, or on its error), StatusCode, ErrorCode (the AF code from the
            error body, or 'Token' when no token could be issued) and Error;
          - Kind 'Blob', once per blob: TenantId, Blob, Skipped (dropped by the raw check), RecordCount (records in a
            parsed blob), Records (the kept raw records), StatusCode, ErrorCode and Error.
        TenantDone is true on the last object of a tenant, once nothing of it is left in flight. At most MaxConcurrency
        responses are held at once, and a pipeline consumer holds one blob's records at a time.

        A stopped pipeline cancels the requests in flight and ends the function.

        A blob whose raw JSON contains none of its tenant's anchor needles (Get-CIPPAuditLogRuleAnchor) is dropped without
        being parsed, and otherwise it is parsed and only the records Select-CIPPAuditLogCandidate keeps are returned. The
        raw check is a case-insensitive search (Microsoft writes compact JSON), so it only ever lets extra blobs through,
        and it never drops a blob holding an item named Operation, which the engine would flatten over the record's own.
        Prefilters maps a tenant id to its Get-CIPPAuditLogPrefilter result; a tenant without one, or with $null, keeps
        every record. Seen maps a tenant id to a set of the first 18 characters of the record Ids already delivered by an
        earlier blob (Microsoft's blobs of one stream repeat the records of the blobs before them); those records are not
        built, and a blob's SeenSkipped says how many were left out. With SeenLoader, a tenant missing from Seen gets its set
        from SeenLoader (called with the tenant id) the first time one of its blobs is parsed, so a set is only held while it is used.

        Every request is cancelled and tried again (twice) when it takes longer than ListTimeoutSec or BlobTimeoutSec, each retry
        allowing twice as long, since a stalled call is a fresh try next time. At most MaxBufferMB of response bodies wait to be
        taken (soft): big blobs lower the number of downloads running at once. The queue is disposed when the function ends, however it ends.

        ListOnly lists without downloading. Blobs downloads the given blobs (listing entries of any tenants, each with
        TenantId, contentUri and contentId; other properties ride along on the result's Blob) without listing.

        Tokens are delegated, as for the rest of CIPP's tenant access: the SAM app needs the ActivityFeed.Read delegated
        permission consented in the tenant (the permissions update does it), or the API answers AF10001.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        [object[]]$Queries = @(),
        [object[]]$Blobs = @(),
        [switch]$ListOnly,
        [hashtable]$Prefilters = @{},
        [hashtable]$Seen = @{},
        [scriptblock]$SeenLoader,
        [int]$MaxConcurrency = 32,
        [int]$ListTimeoutSec = 3,
        [int]$BlobTimeoutSec = 8,
        [int]$MaxBufferMB = 64
    )

    end {
        $UserAgent = Get-CippUserAgent
        $Queue = [CIPP.CIPPConcurrentQueue]::new($MaxConcurrency, 2, ($PSCmdlet.PipelineStopToken ?? $global:CraftPipelineStopToken), [long]$MaxBufferMB * 1MB)
        # Queue index -> the listing a page belongs to, or the blob result a download fills.
        $Work = @{}
        # Tenant id -> objects still to be emitted for it.
        $Open = @{}
        $Tokens = @{}
        $TokenErrors = @{}
        $RawNeedles = @{}
        $Shadows = @{}

        foreach ($Query in $Queries) { $Open[[string]$Query.TenantId] = 1 + [int]$Open[[string]$Query.TenantId] }
        foreach ($Blob in $Blobs) { $Open[[string]$Blob.TenantId] = 1 + [int]$Open[[string]$Blob.TenantId] }
        foreach ($TenantId in @($Open.Keys)) {
            # Searched for in every blob of the tenant: the first items are the ones the engine flattens over a record's own Operation and
            # ClientIP, and UserId and UserKey when a rule is anchored on one (the record is then built whole), the rest are the needles of the tenant's
            # rules. No prefilter, no check.
            $Shadows[$TenantId] = if ($null -ne $Prefilters[$TenantId].UserIndex -and $Prefilters[$TenantId].UserIndex.Count -gt 0) { 4 } else { 2 }
            $RawNeedles[$TenantId] = if ($null -ne $Prefilters[$TenantId]) { [string[]](@('"Name":"Operation"', '"Name":"ClientIP"', '"Name":"UserId"', '"Name":"UserKey"')[0..($Shadows[$TenantId] - 1)] + @($Prefilters[$TenantId].Needles)) }
            try {
                $Tokens[$TenantId] = (Get-GraphToken -tenantid $TenantId -scope 'https://manage.office.com/.default').Authorization
            } catch {
                $Tokens[$TenantId] = $null
                $TokenErrors[$TenantId] = $_.Exception.Message
            }
        }
        foreach ($Query in $Queries) {
            $TenantId = [string]$Query.TenantId
            $Listing = [pscustomobject]@{
                Kind         = 'Listing'
                TenantFilter = $Query.TenantFilter
                TenantId     = $Query.TenantId
                ContentType  = $Query.ContentType
                StartTime    = $Query.StartTime
                EndTime      = $Query.EndTime
                Blobs        = [System.Collections.Generic.List[object]]::new()
                Complete     = $true
                StatusCode   = 0
                ErrorCode    = $null
                Error        = $null
                TenantDone   = $false
            }
            if (-not $Tokens[$TenantId]) {
                $Listing.ErrorCode = 'Token'
                $Listing.Error = $TokenErrors[$TenantId] ?? 'No token for the Office 365 Management API'
                $Open[$TenantId]--
                $Listing.TenantDone = $Open[$TenantId] -eq 0
                $Listing
                continue
            }
            $Request = [CIPP.CIPPConcurrentRequest]::new()
            $Request.TimeoutSec = $ListTimeoutSec
            $Request.Uri = 'https://manage.office.com/api/v1.0/{0}/activity/feed/subscriptions/content?contentType={1}&startTime={2:yyyy-MM-ddTHH:mm:ss}&endTime={3:yyyy-MM-ddTHH:mm:ss}&PublisherIdentifier={4}' -f $TenantId, $Query.ContentType, ([datetime]$Query.StartTime).ToUniversalTime(), ([datetime]$Query.EndTime).ToUniversalTime(), $env:TenantID
            $Request.Headers = [System.Collections.Generic.Dictionary[string, string]]::new()
            $Request.Headers['Authorization'] = $Tokens[$TenantId]
            $Request.Headers['User-Agent'] = $UserAgent
            $Work[$Queue.Add($Request)] = @{ Listing = $Listing }
        }
        foreach ($Blob in $Blobs) {
            $TenantId = [string]$Blob.TenantId
            $Result = [pscustomobject]@{ Kind = 'Blob'; TenantId = $TenantId; Blob = $Blob; Skipped = $false; RecordCount = 0; Records = @(); SeenSkipped = 0; AlertFlags = $null; ParseMs = 0; IndexMs = 0; Counts = $null; StatusCode = 0; ErrorCode = $null; Error = $null; TenantDone = $false }
            if (-not $Tokens[$TenantId]) {
                $Result.ErrorCode = 'Token'
                $Result.Error = $TokenErrors[$TenantId] ?? 'No token for the Office 365 Management API'
                $Open[$TenantId]--
                $Result.TenantDone = $Open[$TenantId] -eq 0
                $Result
                continue
            }
            $Request = [CIPP.CIPPConcurrentRequest]::new()
            $Request.TimeoutSec = $BlobTimeoutSec
            $Request.Uri = '{0}?PublisherIdentifier={1}' -f $Blob.contentUri, $env:TenantID
            $Request.Headers = [System.Collections.Generic.Dictionary[string, string]]::new()
            $Request.Headers['Authorization'] = $Tokens[$TenantId]
            $Request.Headers['User-Agent'] = $UserAgent
            $Work[$Queue.Add($Request)] = @{ Result = $Result }
        }

        while ($null -ne ($Done = $Queue.Next())) {
            $Entry = $Work[$Done.Index]
            $Work.Remove($Done.Index)

            if ($Entry.Listing) {
                $Listing = $Entry.Listing
                $TenantId = [string]$Listing.TenantId
                $Listing.StatusCode = $Done.StatusCode
                if ($Done.Error) {
                    $Listing.Error = if ($Done.TimedOut) { "No answer from the Management API in time ($($Done.Attempts) attempts)" } else { $Done.Error }
                } elseif (-not $Done.IsSuccess) {
                    $Body = if ($Done.Result.HasContent) { $Done.Result.Content }
                    $Parsed = try { [CIPP.CippJson]::ConvertFromJson([string]$Body) } catch { $null }
                    $Listing.ErrorCode = $Parsed.error.code
                    $Listing.Error = $Parsed.error.message ?? $Body ?? "HTTP $($Done.StatusCode)"
                } else {
                    # The next page goes in ahead of this page's downloads, so a long listing is not read behind them.
                    $NextPage = $null
                    $HasNext = $Done.Result.ResponseHeaders.TryGetValue('NextPageUri', [ref]$NextPage) -and $NextPage
                    if ($HasNext) {
                        $Request = [CIPP.CIPPConcurrentRequest]::new()
                        $Request.TimeoutSec = $ListTimeoutSec
                        $Request.Uri = [string]$NextPage[0]
                        if ($Request.Uri -notmatch 'PublisherIdentifier=') { $Request.Uri = '{0}&PublisherIdentifier={1}' -f $Request.Uri, $env:TenantID }
                        $Request.Headers = [System.Collections.Generic.Dictionary[string, string]]::new()
                        $Request.Headers['Authorization'] = $Tokens[$TenantId]
                        $Request.Headers['User-Agent'] = $UserAgent
                        $Work[$Queue.Add($Request)] = $Entry
                    }
                    $PageBlobs = [System.Collections.Generic.List[object]]::new()
                    if ($Done.Result.HasContent) {
                        foreach ($Blob in [CIPP.CippJson]::ConvertFromResponse($Done.Result)) {
                            $PageBlobs.Add($Blob)
                            if ($ListOnly) { continue }
                            $Request = [CIPP.CIPPConcurrentRequest]::new()
                            $Request.TimeoutSec = $BlobTimeoutSec
                            $Request.Uri = '{0}?PublisherIdentifier={1}' -f $Blob.contentUri, $env:TenantID
                            $Request.Headers = [System.Collections.Generic.Dictionary[string, string]]::new()
                            $Request.Headers['Authorization'] = $Tokens[$TenantId]
                            $Request.Headers['User-Agent'] = $UserAgent
                            $Open[$TenantId]++
                            $Work[$Queue.Add($Request)] = @{ Result = [pscustomobject]@{ Kind = 'Blob'; TenantId = $TenantId; Blob = $Blob; Skipped = $false; RecordCount = 0; Records = @(); SeenSkipped = 0; AlertFlags = $null; ParseMs = 0; IndexMs = 0; Counts = $null; StatusCode = 0; ErrorCode = $null; Error = $null; TenantDone = $false } }
                        }
                    }
                    if ($HasNext) {
                        [pscustomobject]@{
                            Kind = 'Listing'; TenantFilter = $Listing.TenantFilter; TenantId = $Listing.TenantId; ContentType = $Listing.ContentType
                            StartTime = $Listing.StartTime; EndTime = $Listing.EndTime; Blobs = $PageBlobs; Complete = $false
                            StatusCode = $Done.StatusCode; ErrorCode = $null; Error = $null; TenantDone = $false
                        }
                        continue
                    }
                    $Listing.Blobs = $PageBlobs
                }
                $Listing.Complete = $true
                $Open[$TenantId]--
                $Listing.TenantDone = $Open[$TenantId] -eq 0
                $Listing
                continue
            }

            $Result = $Entry.Result
            $Result.StatusCode = $Done.StatusCode
            if ($Done.Error) {
                $Result.Error = if ($Done.TimedOut) { "No answer from the Management API in time ($($Done.Attempts) attempts)" } else { $Done.Error }
            } elseif (-not $Done.IsSuccess) {
                $Body = if ($Done.Result.HasContent) { $Done.Result.Content }
                $Parsed = try { [CIPP.CippJson]::ConvertFromJson([string]$Body) } catch { $null }
                $Result.ErrorCode = $Parsed.error.code
                $Result.Error = $Parsed.error.message ?? $Body ?? "HTTP $($Done.StatusCode)"
            } elseif ($Done.Result.HasContent) {
                $ParseSw = [System.Diagnostics.Stopwatch]::StartNew()
                try {
                    $Found = $true
                    $Shadowed = $true
                    if ($null -ne $RawNeedles[$Result.TenantId]) {
                        # Searched on the body's bytes, never as a string: a body holding none of the needles has nothing a rule could match.
                        $Hits = [CIPP.RawSearch]::Find($Done.Result, $RawNeedles[$Result.TenantId])
                        $Shadowed = $Hits[0] -or $Hits[1] -or ($Shadows[$Result.TenantId] -gt 2 -and ($Hits[2] -or $Hits[3]))
                        $Found = $Hits -contains $true
                    }
                    if ($Found -and $SeenLoader -and -not $Seen.ContainsKey($Result.TenantId)) { $Seen[$Result.TenantId] = & $SeenLoader $Result.TenantId }
                    # Only the records worth building are built, from the response's bytes, and threshold rules count from the
                    # index without building any; a body that is not an array has no index.
                    $Thresholds = $Prefilters[$Result.TenantId].Thresholds
                    $IndexSw = [System.Diagnostics.Stopwatch]::StartNew()
                    $Indexed = if ($Found -and (-not $Shadowed -or $Thresholds)) { [CIPP.CippJson]::IndexRecords($Done.Result, [string[]]@('Operation', 'ClientIP', 'UserId', 'CreationTime', 'Id', 'UserKey'), [string[]]$Prefilters[$Result.TenantId].RecordNeedles) }
                    $Result.IndexMs = $IndexSw.Elapsed.TotalMilliseconds
                    if ($null -ne $Indexed -and -not $Shadowed) {
                        $Result.RecordCount = $Indexed.Count
                        $SeenSkipped = 0
                        $AlertFlags = $null
                        $Result.Records = @(Select-CIPPAuditLogCandidate -Prefilter $Prefilters[$Result.TenantId] -Index $Indexed -SeenRecords $Seen[$Result.TenantId] -SkippedSeen ([ref]$SeenSkipped) -AlertFlags ([ref]$AlertFlags))
                        $Result.AlertFlags = $AlertFlags
                        $Result.SeenSkipped = $SeenSkipped
                    } elseif ($Found) {
                        # The response object, not its text, so the blob is parsed from its bytes without a string copy.
                        $Records = @([CIPP.CippJson]::ConvertFromResponse($Done.Result))
                        $Result.RecordCount = $Records.Count
                        $SeenSkipped = 0
                        $AlertFlags = $null
                        $Result.Records = @(Select-CIPPAuditLogCandidate -Prefilter $Prefilters[$Result.TenantId] -Records $Records -SeenRecords $Seen[$Result.TenantId] -SkippedSeen ([ref]$SeenSkipped) -AlertFlags ([ref]$AlertFlags))
                        $Result.AlertFlags = $AlertFlags
                        $Result.SeenSkipped = $SeenSkipped
                        $Records = $null
                    } else {
                        $Result.Skipped = $true
                    }
                    if ($Thresholds -and $null -ne $Indexed) {
                        # Per threshold rule: the positions of the records of its operations, with the index they are read from.
                        $Result.Counts = @(for ($t = 0; $t -lt $Thresholds.Count; $t++) {
                                $At = $Indexed.IndicesWhere(0, $Thresholds[$t].Operations)
                                if ($At.Length -gt 0) { [pscustomobject]@{ Threshold = $t; Indices = $At; Index = $Indexed } }
                            })
                    }
                    $Indexed = $null
                } catch {
                    $Result.Error = "Could not parse the blob: $($_.Exception.Message)"
                }
                $Result.ParseMs = $ParseSw.Elapsed.TotalMilliseconds
            }
            $Done = $null
            $Open[$Result.TenantId]--
            $Result.TenantDone = $Open[$Result.TenantId] -eq 0
            $Result
        }
    }

    clean {
        if ($Queue) { $Queue.Dispose() }
    }
}
