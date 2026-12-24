function Select-CIPPAuditLogCandidate {
    <#
    .SYNOPSIS
        The records a Get-CIPPAuditLogPrefilter result keeps: those at least one rule could match.
    .DESCRIPTION
        Records: a Graph search record is tested on its auditData, which is what Test-CIPPAuditLogRules matches; a feed
        record is the audit record itself. A rule that throws on a record keeps it. A $null prefilter keeps every record.

        Index (a [CIPP.CippJson]::IndexRecords index of Operation and ClientIP, with the prefilter's RecordNeedles):
        only the records worth building are built, then tested as above. A record is worth building when some rule's
        anchor allows its Operation and its text holds every needle group of that rule, and, if every such rule has
        location conditions, its address resolves to a location one of them accepts (addresses are resolved once per
        prefilter, in one batch per call). The caller must not index a blob in which an item named
        Operation or ClientIP could replace the record's own, since the engine flattens such items over them.

        AlertFlags receives, for an indexed call, one flag per record returned: true when some alert rule wants the record, false
        when only Account Monitoring does, so such a record does not go through the alert engine as well.

        SeenRecords (a set of the first 18 characters of record Ids): a kept record whose Id is in it is left out, since an earlier
        blob of the same stream already delivered it, and SkippedSeen receives how many were. The Index's fifth column is
        the Id. A record without an Id is never seen.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        $Prefilter,
        [object[]]$Records,
        $Index,
        [System.Collections.Generic.HashSet[string]]$SeenRecords,
        [ref]$SkippedSeen,
        [ref]$AlertFlags
    )

    $Skipped = 0

    # Operation -> the Index entries it can satisfy, their rules, and whether every one of them needs a location; memoised.
    $Choose = {
        param($Operation)
        $Entries = @(foreach ($Entry in $Prefilter.Index) {
                if ($Entry.Literals.Contains($Operation) -or $Entry.Patterns.Where({ $_.IsMatch($Operation) }, 'First').Count -gt 0) { $Entry }
            })
        $AlertEntries = @($Entries.Where({ -not $_.Monitor }))
        $Choice = [pscustomobject]@{
            Entries      = $Entries
            Rules        = @(foreach ($Entry in $Entries) { $Entry.Rule })
            AlertEntries = $AlertEntries
            AlertRules   = @(foreach ($Entry in $AlertEntries) { $Entry.Rule })
            HasMonitor   = $Entries.Count -gt $AlertEntries.Count
            AlertGated   = $AlertEntries.Count -gt 0 -and $AlertEntries.Where({ $null -eq $_.Location }, 'First').Count -eq 0
        }
        $Prefilter.ByOperation[$Operation] = $Choice
        $Choice
    }

    if ($null -ne $Index) {
        if ($Index.Count -eq 0) { return }
        if ($null -eq $Prefilter) {
            # Assigned, not emitted: an if would unroll a one-record column to its string.
            $Ids = $null
            if ($null -ne $SeenRecords -and $Index.Values.Length -gt 4) { $Ids = $Index.Values[4] }
            $Picked = [System.Collections.Generic.List[int]]::new()
            for ($i = 0; $i -lt $Index.Count; $i++) {
                if ($null -ne $Ids -and $Ids[$i] -and $SeenRecords.Contains($Ids[$i].Substring(0, [Math]::Min(18, $Ids[$i].Length)))) { $Skipped++; continue }
                $Picked.Add($i)
            }
            if ($null -ne $SkippedSeen) { $SkippedSeen.Value = $Skipped }
            if ($Picked.Count -eq 0) { return }
            return [CIPP.CippJson]::ConvertFromIndex($Index, $Picked.ToArray())
        }
        # The engine's normalisation of a client address (no port, no brackets).
        $IpRegex = [regex]'^(?<IP>(?:\d{1,3}(?:\.\d{1,3}){3}|\[[0-9a-fA-F:]+\]|[0-9a-fA-F:]+))(?::\d+)?$'
        $Ops = $Index.Values[0]
        $Ips = $Index.Values[1]
        $Masks = $Index.Masks
        $Keys = [string[]]::new($Index.Count)
        $Keep = [bool[]]::new($Index.Count)
        $ForAlert = [bool[]]::new($Index.Count)
        $Choices = [object[]]::new($Index.Count)
        $Pending = [System.Collections.Generic.List[int]]::new()
        $Lookup = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        # Only the records whose Operation some rule reads are visited: a blob holds tens of thousands of records, nearly all of an
        # operation no rule wants, and visiting each from PowerShell cost more than reading the blob.
        $Wanted = [System.Collections.Generic.List[string]]::new()
        foreach ($Operation in [System.Collections.Generic.HashSet[string]]::new([string[]]$Ops, [System.StringComparer]::OrdinalIgnoreCase)) {
            $Choice = $null
            if (-not $Prefilter.ByOperation.TryGetValue($Operation, [ref]$Choice)) { $Choice = & $Choose $Operation }
            if ($Choice.Entries.Count -gt 0) { $Wanted.Add($Operation) }
        }
        $Candidates = $Index.IndicesWhere(0, $Wanted)
        foreach ($i in $Candidates) {
            $Operation = [string]$Ops[$i]
            $Choice = $null
            if (-not $Prefilter.ByOperation.TryGetValue($Operation, [ref]$Choice)) { $Choice = & $Choose $Operation }
            if ($Choice.Entries.Count -eq 0) { continue }
            if ($null -ne $Masks) {
                # Only the rules whose needles the record's text holds: "<operation>`n<mask>" -> those entries.
                $Key = "$Operation`n$($Masks[$i])"
                $Narrowed = $null
                if (-not $Prefilter.Masked.TryGetValue($Key, [ref]$Narrowed)) {
                    $Mask = $Masks[$i]
                    $Entries = @(foreach ($Entry in $Choice.Entries) {
                            $Holds = $true
                            foreach ($Group in $Entry.Groups) { if (($Mask -band $Group) -eq 0) { $Holds = $false; break } }
                            if ($Holds) { $Entry }
                        })
                    $AlertEntries = @($Entries.Where({ -not $_.Monitor }))
                    $Narrowed = [pscustomobject]@{
                        Entries      = $Entries
                        AlertEntries = $AlertEntries
                        HasMonitor   = $Entries.Count -gt $AlertEntries.Count
                        AlertGated   = $AlertEntries.Count -gt 0 -and $AlertEntries.Where({ $null -eq $_.Location }, 'First').Count -eq 0
                    }
                    $Prefilter.Masked[$Key] = $Narrowed
                }
                $Choice = $Narrowed
                if ($Choice.Entries.Count -eq 0) { continue }
                $Keys[$i] = $Key
            } else { $Keys[$i] = $Operation }
            $Choices[$i] = $Choice
            # Only Account Monitoring reads this operation: it is kept for it, and the alert rules never see it.
            if ($Choice.AlertEntries.Count -eq 0) { $Keep[$i] = $true; continue }
            if (-not $Choice.AlertGated) { $Keep[$i] = $true; $ForAlert[$i] = $true; continue }
            # Every alert rule needs a location: no address, or one the engine cannot place, cannot match them.
            $Ip = [string]$Ips[$i]
            if (-not $Ip -or $Ip -match '[X]+') { $Keep[$i] = $Choice.HasMonitor; continue }
            $Ip = $IpRegex.Replace($Ip, '$1') -replace '[\[\]]', ''
            $Ips[$i] = $Ip
            if (-not $Prefilter.Geo.ContainsKey($Ip)) { [void]$Lookup.Add($Ip) }
            $Pending.Add($i)
        }
        if ($Lookup.Count -gt 0) {
            $Found = try { Get-CIPPGeoIPLocationBatch -IPs @($Lookup) } catch { @{} }
            foreach ($Ip in $Lookup) {
                $Loc = $Found[$Ip]
                $Prefilter.Geo[$Ip] = if ($Loc) { [pscustomobject]@{ HasLocationData = $true; CIPPGeoLocation = $Loc.CountryOrRegion; CIPPBadRepIP = $Loc.Proxy; CIPPHostedIP = $Loc.Hosting } }
            }
        }
        foreach ($i in $Pending) {
            $Key = "$($Keys[$i])`n$($Ips[$i])"
            $Kept = $false
            if (-not $Prefilter.Gates.TryGetValue($Key, [ref]$Kept)) {
                $Seen = $Prefilter.Geo[$Ips[$i]]
                $Entries = $Choices[$i].AlertEntries
                $Kept = $null -ne $Seen -and $Entries.Where({ @($Seen).Where($_.Location, 'First').Count -gt 0 }, 'First').Count -gt 0
                $Prefilter.Gates[$Key] = $Kept
            }
            $ForAlert[$i] = $Kept
            $Keep[$i] = $Kept -or $Choices[$i].HasMonitor
        }
        $Picked = [System.Collections.Generic.List[int]]::new()
        $PickedAlert = [System.Collections.Generic.List[bool]]::new()
        # Assigned, not emitted: an if would unroll a one-record column to its string.
        $Ids = $null
        if ($null -ne $SeenRecords -and $Index.Values.Length -gt 4) { $Ids = $Index.Values[4] }
        foreach ($i in $Candidates) {
            if (-not $Keep[$i]) { continue }
            if ($null -ne $Ids -and $Ids[$i] -and $SeenRecords.Contains($Ids[$i].Substring(0, [Math]::Min(18, $Ids[$i].Length)))) { $Skipped++; continue }
            $Picked.Add($i)
            $PickedAlert.Add($ForAlert[$i])
        }
        if ($null -ne $SkippedSeen) { $SkippedSeen.Value = $Skipped }
        if ($Picked.Count -eq 0) { return }
        $Records = [CIPP.CippJson]::ConvertFromIndex($Index, $Picked.ToArray())
        $FlagsIn = $PickedAlert.ToArray()
        $EmitFlags = [System.Collections.Generic.List[bool]]::new()
    }

    $At = -1
    foreach ($Record in $Records) {
        $At++
        if ($null -ne $SeenRecords -and $Record.Id -and $SeenRecords.Contains(([string]$Record.Id).Substring(0, [Math]::Min(18, ([string]$Record.Id).Length)))) { $Skipped++; continue }
        $View = $Record.auditData ?? $Record
        if ($null -eq $Prefilter -or $null -eq $View) { $Record; if ($null -ne $FlagsIn) { $EmitFlags.Add($true) }; continue }
        $Rules = $Prefilter.Rules
        $AlertRules = $Prefilter.AlertRules
        $HasMonitor = $Prefilter.HasMonitor
        # A rule can only match a record whose Operation its anchor allows, unless the engine's flattening of an item
        # named Operation replaces the record's own.
        if ($Prefilter.Index -and -not ($View.ExtendedProperties.Name -contains 'Operation' -or $View.DeviceProperties.Name -contains 'Operation' -or $View.parameters.Name -contains 'Operation' -or $View.ModifiedProperties.Name -contains 'Operation')) {
            $Operation = [string]$View.Operation
            $Choice = $null
            if (-not $Prefilter.ByOperation.TryGetValue($Operation, [ref]$Choice)) { $Choice = & $Choose $Operation }
            $Rules = $Choice.Rules
            $AlertRules = $Choice.AlertRules
            $HasMonitor = $Choice.HasMonitor
        }
        if ($null -ne $FlagsIn) {
            # Only a record the alert rules still want is tested against them; one kept for Account Monitoring alone is not.
            $WantedByAlert = $false
            if ($FlagsIn[$At]) {
                foreach ($Rule in $AlertRules) {
                    $Kept = try { @($View).Where($Rule, 'First').Count -gt 0 } catch { $true }
                    if ($Kept) { $WantedByAlert = $true; break }
                }
            }
            if ($WantedByAlert -or $HasMonitor) { $Record; $EmitFlags.Add($WantedByAlert) }
            continue
        }
        foreach ($Rule in $Rules) {
            $Kept = try { @($View).Where($Rule, 'First').Count -gt 0 } catch { $true }
            if ($Kept) { $Record; break }
        }
    }
    if ($null -ne $SkippedSeen) { $SkippedSeen.Value = $Skipped }
    if ($null -ne $FlagsIn -and $null -ne $AlertFlags) { $AlertFlags.Value = $EmitFlags.ToArray() }
}
