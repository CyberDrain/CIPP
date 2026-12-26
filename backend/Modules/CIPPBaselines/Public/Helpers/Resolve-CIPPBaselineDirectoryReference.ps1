function Resolve-CIPPBaselineDirectoryReference {
    <#
    .SYNOPSIS
        Resolves the group or user names and ids a baseline is configured with to directory objects.
    .DESCRIPTION
        Matches every reference against the tenant's Groups or Users cache first. The caches are
        collected once a day, so a group or user created since then is missing from them: every
        reference the cache cannot match is looked up live, all of them in one Graph batch, before
        it is reported as not found. A prefix or wildcard pattern can gain a match from a group
        created since, so a pattern is always looked up live and the live answer replaces the cache's.
        With CacheOnly nothing is looked up or collected, and a cache older than 48 hours is not used.

        A reference matches by id, then by name. Users also match by user principal name. Group
        names match per NameMatch, ignoring case:
          Exact     the display name
          Prefix    every name starting with the reference; with PreferExact, only the exact name
                    when one exists
          Wildcard  -like, with [ and ] taken literally

        Returns a hashtable:
          Matches  reference -> the objects it matched (an empty list when nothing matched)
          Failed   reference -> why the live lookup failed; such a reference is unknown, not missing
          ById     id -> object, for every cached and live object, to name ids the tenant holds
          Missing  the references that matched nothing and whose lookup did not fail. A wildcard
                   pattern is never missing: matching nothing is a valid state for a pattern.
          Reason   why the references cannot all be used, for a hook's NoDataReason; empty when they
                   can. A failed lookup comes first, because then whether anything is missing is unknown.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$TenantFilter,
        [Parameter(Mandatory = $true)]
        [ValidateSet('Group', 'User')]
        [string]$Kind,
        [string[]]$Reference,
        [ValidateSet('Exact', 'Prefix', 'Wildcard')]
        [string]$NameMatch = 'Exact',
        [switch]$PreferExact,
        # Fields beyond id, displayName and userPrincipalName the caller reads on the returned objects
        [string[]]$Fields = @(),
        [switch]$CacheOnly
    )

    $Resolved = @{}
    $Failed = @{}
    $ById = @{}
    $Wanted = @(foreach ($Ref in $Reference) { $Ref = "$Ref".Trim(); if ($Ref) { $Ref } }) | Select-Object -Unique
    if (@($Wanted).Count -eq 0) { return @{ Matches = $Resolved; Failed = $Failed; ById = $ById; Missing = @(); Reason = '' } }

    $Select = @(@('id', 'displayName') + @(if ($Kind -eq 'User') { 'userPrincipalName' }) + $Fields) | Select-Object -Unique
    $CacheType = if ($Kind -eq 'User') { 'Users' } else { 'Groups' }
    if ($CacheOnly) {
        $Count = @(Get-CIPPDbItem -TenantFilter $TenantFilter -Type $CacheType -CountsOnly)[0]
        $Collected = $Count.Timestamp
        if (-not $Collected -or [DateTimeOffset]$Collected -lt [DateTimeOffset]::UtcNow.AddHours(-48)) {
            return @{ Matches = $Resolved; Failed = $Failed; ById = $ById; Missing = @(); Reason = "CIPP's synced $($CacheType.ToLower()) are missing or more than 48 hours old; run Sync $CacheType Report" }
        }
        # A sync that found none keeps the old rows and only sets the count to zero.
        $Rows = @(if ($Count.DataCount -ne 0) { New-CIPPDbRequest -TenantFilter $TenantFilter -Type $CacheType -Fields $Select })
    } else {
        $Rows = @(Get-CIPPBaselineCacheRows -TenantFilter $TenantFilter -Type $CacheType -Fields $Select)
    }
    $ByName = @{}
    $ByUpn = @{}
    foreach ($Row in $Rows) {
        if (-not $Row.id) { continue }
        $ById["$($Row.id)"] = $Row
        $Name = "$($Row.displayName)".Trim()
        if ($Name) {
            if (-not $ByName.ContainsKey($Name)) { $ByName[$Name] = [System.Collections.Generic.List[object]]::new() }
            $ByName[$Name].Add($Row)
        }
        if ($Row.userPrincipalName) { $ByUpn["$($Row.userPrincipalName)"] = $Row }
    }

    $Guid = [guid]::Empty
    $Requests = [System.Collections.Generic.List[hashtable]]::new()
    $RefByRequest = @{}
    foreach ($Ref in $Wanted) {
        $Found = [System.Collections.Generic.List[object]]::new()
        $IsId = [guid]::TryParse($Ref, [ref]$Guid)
        $IsPattern = $Kind -eq 'Group' -and ($NameMatch -eq 'Prefix' -or ($NameMatch -eq 'Wildcard' -and $Ref -match '[\*\?]'))
        if ($ById.ContainsKey($Ref)) {
            $Found.Add($ById[$Ref])
            $IsPattern = $false
        } elseif ($Kind -eq 'User' -and $ByUpn.ContainsKey($Ref)) {
            $Found.Add($ByUpn[$Ref])
        } elseif ($ByName.ContainsKey($Ref) -and (-not $IsPattern -or $PreferExact)) {
            foreach ($Row in $ByName[$Ref]) { $Found.Add($Row) }
            $IsPattern = $false
        } elseif ($IsPattern) {
            # The cache's matches stand only when the pattern cannot be looked up live
            $Pattern = $Ref -replace '\[', '`[' -replace '\]', '`]'
            foreach ($Row in $Rows) {
                $Name = "$($Row.displayName)"
                if (($NameMatch -eq 'Prefix' -and $Name.StartsWith($Ref, [System.StringComparison]::OrdinalIgnoreCase)) -or
                    ($NameMatch -eq 'Wildcard' -and $Name -like $Pattern)) { $Found.Add($Row) }
            }
        }
        $Resolved[$Ref] = $Found
        if ($Found.Count -gt 0 -and -not $IsPattern) { continue }

        # Graph filters cannot express -like: look up by the literal text before the first wildcard
        $Literal = if ($Kind -eq 'Group' -and $NameMatch -eq 'Wildcard') { ($Ref -split '[\*\?\[]', 2)[0] } else { $Ref }
        if ($CacheOnly -or -not $Literal) { continue }
        $Quoted = $Literal.Replace("'", "''")
        $Path = if ($Kind -eq 'User') { 'users' } else { 'groups' }
        $Url = if ($IsId -or ($Kind -eq 'User' -and $Ref.Contains('@'))) {
            "$Path/$([uri]::EscapeDataString($Ref))?`$select=$($Select -join ',')"
        } else {
            $Filter = if ($Literal -ne $Ref -or $NameMatch -eq 'Prefix') { "startswith(displayName,'$Quoted')" } else { "displayName eq '$Quoted'" }
            "$Path`?`$filter=$([uri]::EscapeDataString($Filter))&`$select=$($Select -join ',')&`$top=999"
        }
        $Id = "$($Requests.Count)"
        $RefByRequest[$Id] = $Ref
        $Requests.Add(@{ id = $Id; method = 'GET'; url = $Url })
    }
    $Responses = @()
    if ($Requests.Count -gt 0) {
        try {
            $Responses = @(New-GraphBulkRequest -tenantid $TenantFilter -Requests @($Requests))
        } catch {
            foreach ($Ref in $RefByRequest.Values) { $Failed[$Ref] = $_.Exception.Message }
        }
    }
    foreach ($Response in $Responses) {
        $Ref = $RefByRequest["$($Response.id)"]
        if (-not $Ref) { continue }
        $Status = [int]$Response.status
        if ($Status -eq 404) { continue }
        if ($Status -lt 200 -or $Status -gt 299) { $Failed[$Ref] = "$($Response.body.error.message ?? "Graph returned status $Status")"; continue }
        $Live = if ($Response.body.id) { @($Response.body) } else { @(@($Response.body.value).Where({ $_.id })) }
        if ($Kind -eq 'Group' -and $NameMatch -eq 'Wildcard') {
            $Pattern = $Ref -replace '\[', '`[' -replace '\]', '`]'
            $Live = @($Live.Where({ "$($_.displayName)" -like $Pattern }))
        } elseif ($Kind -eq 'Group' -and $NameMatch -eq 'Prefix' -and $PreferExact) {
            $Exact = @($Live.Where({ "$($_.displayName)" -eq $Ref }))
            if ($Exact.Count -gt 0) { $Live = $Exact }
        }
        $Resolved[$Ref] = [System.Collections.Generic.List[object]]::new()
        foreach ($Object in $Live) {
            $ById["$($Object.id)"] = $Object
            $Resolved[$Ref].Add($Object)
        }
    }

    $Noun = $Kind.ToLowerInvariant()
    $Missing = @(foreach ($Ref in $Wanted) {
            if ($Resolved[$Ref].Count -eq 0 -and -not $Failed.ContainsKey($Ref) -and -not ($NameMatch -eq 'Wildcard' -and $Ref -match '[\*\?]')) { $Ref }
        })
    $Reason = if ($Failed.Count -gt 0) {
        (@(foreach ($Entry in $Failed.GetEnumerator()) { "looking up the $Noun '$($Entry.Key)' failed: $($Entry.Value)" }) -join '; ')
    } elseif ($Missing.Count -gt 0) {
        $Label = if ($Kind -eq 'Group') { 'no group named' } else { 'no user' }
        $Where = if ($CacheOnly) { "in CIPP's synced $($CacheType.ToLower()); if it is new, run Sync $CacheType Report" } else { 'exists in this tenant' }
        (@(foreach ($Ref in $Missing) { "$Label '$Ref' $Where" }) -join '; ')
    } else { '' }
    @{ Matches = $Resolved; Failed = $Failed; ById = $ById; Missing = $Missing; Reason = $Reason }
}
