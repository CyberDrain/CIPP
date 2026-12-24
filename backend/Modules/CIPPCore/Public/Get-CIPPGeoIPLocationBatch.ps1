function Get-CIPPGeoIPLocationBatch {
    <#
    .SYNOPSIS
        Resolve many IPs to geo-location in one pass, warming the knownlocationdbv2 cache.
    .DESCRIPTION
        Normalizes + de-dupes the input IPs and drops redacted / reserved / private / link-local
        addresses (never geolocatable). Remaining IPs are seeded from knownlocationdbv2 (fresh
        entries only); cache misses are resolved in bulk via the geoipdb /GetIPInfoBatch endpoint
        (which proxies ip-api's batch API, 100 IPs per upstream request). Successful results are
        written back to knownlocationdbv2 and cachegeoip so later processing is a cache hit.

        Returns a hashtable keyed by normalized IP -> flattened location object
        @{ CountryOrRegion; City; Proxy; Hosting; ASName; Org; Country; Region; RegionName; Zip; Lat;
        Lon; Timezone; ISP; AS; Mobile }. Org is the registered owner, which
        ip-api still reports for ranges no network announces (so ASName is Unknown). Failed/unknown lookups are NOT cached
        (no poisoning) and are absent from the returned hashtable.

        Used both at ingestion (warm the cache up front) and as a per-batch prefetch in the audit
        log processor (so the per-record loop is a pure in-memory lookup).
    .PARAMETER IPs
        IP addresses to resolve. Duplicates, reserved IPs and ports are handled automatically.
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [string[]]$IPs
    )

    # 20s timeout, up to 3 attempts for the geoip HTTP calls. The short timeout stops a single
    # hung IP from stalling the whole batch; the retries ride out transient blips before we give up.
    function Invoke-GeoRetry {
        param([string]$Uri, [string]$Method = 'GET', $Body, [string]$ContentType, [int]$Retries = 3, [int]$TimeoutSec = 20)
        $lastErr = $null
        for ($attempt = 1; $attempt -le $Retries; $attempt++) {
            try {
                if ($PSBoundParameters.ContainsKey('Body')) {
                    return Invoke-CIPPRestMethod -Uri $Uri -Method $Method -Body $Body -ContentType $ContentType -TimeoutSec $TimeoutSec
                } else {
                    return Invoke-CIPPRestMethod -Uri $Uri -Method $Method -TimeoutSec $TimeoutSec
                }
            } catch {
                $lastErr = $_
                if ($attempt -lt $Retries) { Start-Sleep -Milliseconds (300 * $attempt) }
            }
        }
        throw $lastErr
    }

    $ClientIpRegex = [regex]'^(?<IP>(?:\d{1,3}(?:\.\d{1,3}){3}|\[[0-9a-fA-F:]+\]|[0-9a-fA-F:]+))(?::\d+)?$'
    $ReservedIpRegex = [regex]::new(
        '^(?:10\.|127\.|0\.|169\.254\.|192\.168\.|172\.(?:1[6-9]|2[0-9]|3[01])\.|100\.(?:6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7])\.|(?:22[4-9]|23[0-9]|24[0-9]|25[0-5])\.|::1?$|fe[89ab]|f[cd]|ff)',
        [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)

    $Result = @{}

    # Normalize (strip :port / brackets), drop redacted + reserved, de-dupe
    $Distinct = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($ip in $IPs) {
        if ([string]::IsNullOrWhiteSpace($ip)) { continue }
        $clean = $ClientIpRegex.Replace(([string]$ip).Trim(), '$1') -replace '[\[\]]', ''
        if ([string]::IsNullOrWhiteSpace($clean) -or $clean -match '[X]+') { continue }
        if ($ReservedIpRegex.IsMatch($clean)) { continue }
        $null = $Distinct.Add($clean)
    }
    if ($Distinct.Count -eq 0) { return $Result }

    $LocationTable = Get-CIPPTable -TableName 'knownlocationdbv2'
    $ValidAfter = (Get-Date).AddDays(-90).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')

    # In-process memo in front of the table: one table read per distinct IP is the cost of a miss, and egress addresses repeat
    # heavily within and across tenants. Six hours, far inside the table's own 90-day validity, so the memo can only shorten how
    # long a cached answer is reused. One memo per process, shared by every worker and kept across worker recycles. An entry is one
    # string: the expiry in ticks, then the sixteen location fields, rebuilt into the location object on a hit. When the memo
    # is full an eighth of it is dropped, so it stays bounded and keeps what it learned.
    $Memo = [System.AppDomain]::CurrentDomain.GetData('CIPP.GeoIpMemo')
    if ($null -eq $Memo) {
        $Memo = [System.Collections.Concurrent.ConcurrentDictionary[string, string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        [System.AppDomain]::CurrentDomain.SetData('CIPP.GeoIpMemo', $Memo)
    }
    $MemoCap = 50000
    $MemoSep = [char]31
    $MemoNow = [datetime]::UtcNow
    $MemoNowTicks = $MemoNow.Ticks
    $MemoStamp = '{0:D19}' -f $MemoNow.AddHours(6).Ticks
    if ($Memo.Count -ge $MemoCap) {
        $Dropped = 0
        foreach ($MemoEntry in $Memo.ToArray()) {
            $null = $Memo.TryRemove($MemoEntry.Key, [ref]$null)
            if (++$Dropped -ge $MemoCap / 8) { break }
        }
    }

    # 1) Seed from the memo, then knownlocationdbv2 (fresh, non-Unknown entries); collect the misses
    $ToResolve = [System.Collections.Generic.List[string]]::new()
    foreach ($ip in $Distinct) {
        $Memoised = $null
        if ($Memo.TryGetValue($ip, [ref]$Memoised)) {
            $F = $Memoised.Split($MemoSep)
            if ([long]$F[0] -gt $MemoNowTicks) {
                $Result[$ip] = [pscustomobject]@{
                    CountryOrRegion = $F[1]
                    City            = if ($F[2]) { $F[2] }
                    Proxy           = if ($F[3]) { $F[3] }
                    Hosting         = if ($F[4]) { $F[4] }
                    ASName          = $F[5]
                    Org             = $F[6]
                    Country         = $F[7]
                    Region          = if ($F[8]) { $F[8] }
                    RegionName      = if ($F[9]) { $F[9] }
                    Zip             = if ($F[10]) { $F[10] }
                    Lat             = if ($F[11]) { [double]$F[11] }
                    Lon             = if ($F[12]) { [double]$F[12] }
                    Timezone        = if ($F[13]) { $F[13] }
                    ISP             = if ($F[14]) { $F[14] }
                    AS              = if ($F[15]) { $F[15] }
                    Mobile          = if ($F[16]) { $F[16] }
                }
                continue
            }
        }
        $cached = Get-CIPPAzDataTableEntity @LocationTable -Filter "PartitionKey eq 'ip' and RowKey eq '$ip' and Timestamp ge datetime'$ValidAfter'"
        # rows cached before the full lookup result was kept (no Country) are looked up again
        if ($cached -and $cached.Country -and $cached.CountryOrRegion -and $cached.CountryOrRegion -ne 'Unknown' -and -not ($cached.ASName -eq 'Unknown' -and -not $cached.Org)) {
            $Result[$ip] = [pscustomobject]@{
                CountryOrRegion = $cached.CountryOrRegion
                City            = $cached.City
                Proxy           = $cached.Proxy
                Hosting         = $cached.Hosting
                ASName          = $cached.ASName
                Org             = $cached.Org
                Country         = $cached.Country
                Region          = $cached.Region
                RegionName      = $cached.RegionName
                Zip             = $cached.Zip
                Lat             = $cached.Lat
                Lon             = $cached.Lon
                Timezone        = $cached.Timezone
                ISP             = $cached.ISP
                AS              = $cached.AS
                Mobile          = $cached.Mobile
            }
            $Memo[$ip] = $MemoStamp + $MemoSep + (@($cached.CountryOrRegion, $cached.City, $cached.Proxy, $cached.Hosting, $cached.ASName, $cached.Org, $cached.Country, $cached.Region, $cached.RegionName, $cached.Zip, $cached.Lat, $cached.Lon, $cached.Timezone, $cached.ISP, $cached.AS, $cached.Mobile) -join $MemoSep)
        } else {
            $ToResolve.Add($ip)
        }
    }
    if ($ToResolve.Count -eq 0) { return $Result }

    # 2) Bulk-resolve the misses via geoipdb /GetIPInfoBatch (chunk to 100 to bound payloads)
    $CacheGeoIPTable = Get-CippTable -TableName 'cachegeoip'
    $KnownEntities = [System.Collections.Generic.List[object]]::new()
    $CacheGeoEntities = [System.Collections.Generic.List[object]]::new()

    for ($i = 0; $i -lt $ToResolve.Count; $i += 100) {
        $chunk = @($ToResolve[$i..([Math]::Min($i + 99, $ToResolve.Count - 1))])
        $payload = '[' + (($chunk | ForEach-Object { $_ | ConvertTo-Json }) -join ',') + ']'
        $resp = $null
        try {
            $resp = Invoke-GeoRetry -Uri 'https://geoipdb.azurewebsites.net/api/GetIPInfoBatch' -Method POST -Body $payload -ContentType 'application/json'
        } catch {
            #Write-LogMessage -API GeoIPLocation -message "Bulk geoip lookup failed, falling back to single lookups for $($chunk.Count) IP(s): $($_.Exception.Message)" -sev Warning
            $fb = [System.Collections.Generic.List[object]]::new()
            foreach ($ip in $chunk) {
                try {
                    $s = Invoke-GeoRetry -Uri "https://geoipdb.azurewebsites.net/api/GetIPInfo?IP=$ip"
                    if ($s -and $s.status -ne 'fail') { $fb.Add([pscustomobject]@{ query = $ip; status = 'success'; country = $s.country; countryCode = $s.countryCode; region = $s.region; regionName = $s.regionName; city = $s.city; zip = $s.zip; lat = $s.lat; lon = $s.lon; timezone = $s.timezone; isp = $s.isp; org = $s.org; as = $s.as; asname = $s.asname; mobile = $s.mobile; proxy = $s.proxy; hosting = $s.hosting }) }
                } catch { }
            }
            $resp = $fb
        }
        foreach ($r in $resp) {
            $ip = [string]$r.query
            if ([string]::IsNullOrWhiteSpace($ip) -or $r.status -ne 'success') { continue }
            $loc = [pscustomobject]@{
                CountryOrRegion = if ($r.countryCode) { $r.countryCode } else { 'Unknown' }
                City            = if ($r.city) { $r.city } else { 'Unknown' }
                Proxy           = if ($null -ne $r.proxy) { $r.proxy } else { 'Unknown' }
                Hosting         = if ($null -ne $r.hosting) { $r.hosting } else { 'Unknown' }
                ASName          = if ($r.asname) { $r.asname } else { 'Unknown' }
                Org             = if ($r.org) { $r.org } elseif ($r.isp) { $r.isp } else { 'Unknown' }
                Country         = if ($r.country) { $r.country } else { 'Unknown' }
                Region          = $r.region
                RegionName      = $r.regionName
                Zip             = $r.zip
                Lat             = $r.lat
                Lon             = $r.lon
                Timezone        = $r.timezone
                ISP             = $r.isp
                AS              = $r.as
                Mobile          = if ($null -ne $r.mobile) { $r.mobile } else { 'Unknown' }
            }
            $Result[$ip] = $loc
            # Only cache real results - never persist Unknown (no poisoning, matches single path).
            # The memo follows the same rule, or an unresolvable address would be pinned as Unknown
            # for the whole TTL instead of being retried.
            if ($loc.CountryOrRegion -ne 'Unknown') {
                $Memo[$ip] = $MemoStamp + $MemoSep + (@($loc.CountryOrRegion, $loc.City, $loc.Proxy, $loc.Hosting, $loc.ASName, $loc.Org, $loc.Country, $loc.Region, $loc.RegionName, $loc.Zip, $loc.Lat, $loc.Lon, $loc.Timezone, $loc.ISP, $loc.AS, $loc.Mobile) -join $MemoSep)
                $KnownEntity = @{
                    PartitionKey    = 'ip'
                    RowKey          = $ip
                    CountryOrRegion = "$($loc.CountryOrRegion)"
                    City            = "$($loc.City)"
                    Proxy           = "$($loc.Proxy)"
                    Hosting         = "$($loc.Hosting)"
                    ASName          = "$($loc.ASName)"
                    Org             = "$($loc.Org)"
                    Country         = "$($loc.Country)"
                    Region          = "$($loc.Region)"
                    RegionName      = "$($loc.RegionName)"
                    Zip             = "$($loc.Zip)"
                    Timezone        = "$($loc.Timezone)"
                    ISP             = "$($loc.ISP)"
                    AS              = "$($loc.AS)"
                    Mobile          = "$($loc.Mobile)"
                }
                if ($null -ne $loc.Lat) { $KnownEntity.Lat = [double]$loc.Lat }
                if ($null -ne $loc.Lon) { $KnownEntity.Lon = [double]$loc.Lon }
                $KnownEntities.Add($KnownEntity)
                $CacheGeoEntities.Add(@{
                        PartitionKey = 'IP'
                        RowKey       = $ip
                        Data         = [string]($r | ConvertTo-Json -Compress)
                    })
            }
        }
    }

    # 3) Batch-write the caches
    if ($KnownEntities.Count -gt 0) {
        try { $null = Add-CIPPAzDataTableEntity @LocationTable -Entity @($KnownEntities) -Force }
        catch { Write-LogMessage -API GeoIPLocation -message "Failed to cache $($KnownEntities.Count) bulk geo results: $($_.Exception.Message)" -sev Warning }
    }
    if ($CacheGeoEntities.Count -gt 0) {
        try { $null = Add-AzDataTableEntity @CacheGeoIPTable -Entity @($CacheGeoEntities) -Force } catch {}
    }

    return $Result
}
