function Select-CIPPAuditLogCandidate {
    <#
    .SYNOPSIS
        The records a Get-CIPPAuditLogPrefilter result keeps: those at least one rule could match.
    .DESCRIPTION
        Records: a Graph search record is tested on its auditData, which is what Test-CIPPAuditLogRules matches; a feed
        record is the audit record itself. A rule that throws on a record keeps it. A $null prefilter keeps every record.

        Index (a [CIPP.CippJson]::IndexRecords index of Operation, ClientIP and UserId, with the prefilter's RecordNeedles):
        only the records worth building are built, then tested as above. A record is worth building when some rule's
        anchor allows its Operation (or, for a rule anchored on UserId, its UserId) and its text holds every needle group of
        that rule, and, if every such rule has
        location conditions, its address resolves to a location one of them accepts (addresses are resolved once per
        prefilter, in one batch per call). The caller must not index a blob in which an item named
        Operation or ClientIP (or UserId, when the prefilter has rules anchored on it) could replace the record's own, since
        the engine flattens such items over them.

        AlertFlags receives one flag per record returned: true when some alert rule wants the record, false when only Account
        Monitoring does, so such a record does not go through the alert engine as well.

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

    # Index entries -> their rules, and whether every one of them needs a location.
    $MakeChoice = {
        param([object[]]$Entries)
        $AlertEntries = @($Entries.Where({ -not $_.Monitor }))
        [pscustomobject]@{
            Entries      = $Entries
            Rules        = @(foreach ($Entry in $Entries) { $Entry.Rule })
            AlertEntries = $AlertEntries
            AlertRules   = @(foreach ($Entry in $AlertEntries) { $Entry.Rule })
            HasMonitor   = $Entries.Count -gt $AlertEntries.Count
            AlertGated   = $AlertEntries.Count -gt 0 -and $AlertEntries.Where({ $null -eq $_.Location }, 'First').Count -eq 0
        }
    }
    # Operation -> the Index entries it can satisfy; memoised.
    $Choose = {
        param($Operation)
        $Choice = & $MakeChoice @(foreach ($Entry in $Prefilter.Index) {
                if ($Entry.Literals.Contains($Operation) -or $Entry.Patterns.Where({ $_.IsMatch($Operation) }, 'First').Count -gt 0) { $Entry }
            })
        $Prefilter.ByOperation[$Operation] = $Choice
        $Choice
    }
    # UserId or UserKey value -> the UserIndex entries anchored on that field it can satisfy; memoised.
    $ChooseUser = {
        param($Field, $User)
        $Entries = @(foreach ($Entry in $Prefilter.UserIndex) {
                if ($Entry.Field -ne $Field) { continue }
                $Hit = $Entry.Literals.Contains($User)
                if (-not $Hit) { foreach ($Pattern in $Entry.Patterns) { if ($Pattern.IsMatch($User)) { $Hit = $true; break } } }
                if ($Hit) { $Entry }
            })
        $Prefilter.ByUser["$Field`n$User"] = $Entries
        $Entries
    }
    $HasUsers = $null -ne $Prefilter.UserIndex -and $Prefilter.UserIndex.Count -gt 0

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
        $Users = $Index.Values[2]
        # Assigned, not emitted: an if would unroll a one-record column to its string.
        $UserKeys = $null
        if ($Index.Values.Length -gt 5) { $UserKeys = $Index.Values[5] }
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
        if ($HasUsers) {
            # And the records whose UserId or UserKey a rule anchored on that field reads, in record order.
            $Union = $null
            foreach ($Column in @{ Field = 'UserId'; At = 2 }, @{ Field = 'UserKey'; At = 5 }) {
                if ($Index.Values.Length -le $Column.At) { continue }
                $WantedUsers = [System.Collections.Generic.List[string]]::new()
                foreach ($User in [System.Collections.Generic.HashSet[string]]::new([string[]]$Index.Values[$Column.At], [System.StringComparer]::OrdinalIgnoreCase)) {
                    if (-not $User) { continue }
                    $UserEntries = $null
                    if (-not $Prefilter.ByUser.TryGetValue("$($Column.Field)`n$User", [ref]$UserEntries)) {
                        # $ChooseUser inline: a blob holds hundreds of users, and invoking a script block for each cost more than the rest of the pick.
                        $UserEntries = @(foreach ($Entry in $Prefilter.UserIndex) {
                                if ($Entry.Field -ne $Column.Field) { continue }
                                $Hit = $Entry.Literals.Contains($User)
                                if (-not $Hit) { foreach ($Pattern in $Entry.Patterns) { if ($Pattern.IsMatch($User)) { $Hit = $true; break } } }
                                if ($Hit) { $Entry }
                            })
                        $Prefilter.ByUser["$($Column.Field)`n$User"] = $UserEntries
                    }
                    if ($UserEntries.Count -gt 0) { $WantedUsers.Add($User) }
                }
                if ($WantedUsers.Count -gt 0) {
                    $Union ??= [System.Collections.Generic.SortedSet[int]]::new([int[]]$Candidates)
                    $Union.UnionWith([int[]]$Index.IndicesWhere($Column.At, $WantedUsers))
                }
            }
            if ($null -ne $Union) {
                $Candidates = [int[]]::new($Union.Count)
                $Union.CopyTo($Candidates)
            }
        }
        foreach ($i in $Candidates) {
            $Operation = [string]$Ops[$i]
            $Choice = $null
            if (-not $Prefilter.ByOperation.TryGetValue($Operation, [ref]$Choice)) { $Choice = & $Choose $Operation }
            $ChoiceKey = $Operation
            if ($HasUsers) {
                $User = [string]$Users[$i]
                $UserKey = if ($null -ne $UserKeys) { [string]$UserKeys[$i] }
                $UserEntries = $null
                $KeyEntries = $null
                if ($User) { $null = $Prefilter.ByUser.TryGetValue("UserId`n$User", [ref]$UserEntries) }
                if ($UserKey) { $null = $Prefilter.ByUser.TryGetValue("UserKey`n$UserKey", [ref]$KeyEntries) }
                if ($UserEntries.Count -gt 0 -or $KeyEntries.Count -gt 0) {
                    $ChoiceKey = "$Operation`n$User`n$UserKey"
                    $Both = $null
                    if (-not $Prefilter.ByBoth.TryGetValue($ChoiceKey, [ref]$Both)) { $Both = & $MakeChoice (@($Choice.Entries) + @(if ($UserEntries.Count -gt 0) { $UserEntries }) + @(if ($KeyEntries.Count -gt 0) { $KeyEntries })); $Prefilter.ByBoth[$ChoiceKey] = $Both }
                    $Choice = $Both
                }
            }
            if ($Choice.Entries.Count -eq 0) { continue }
            if ($null -ne $Masks) {
                # Only the rules whose needles the record's text holds: "<operation>[`n<user>]`n<mask>" -> those entries.
                $Key = "$ChoiceKey`n$($Masks[$i])"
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
            } else { $Keys[$i] = $ChoiceKey }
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

    if ($null -ne $AlertFlags -and $null -eq $EmitFlags) { $EmitFlags = [System.Collections.Generic.List[bool]]::new() }
    $At = -1
    foreach ($Record in $Records) {
        $At++
        if ($null -ne $SeenRecords -and $Record.Id -and $SeenRecords.Contains(([string]$Record.Id).Substring(0, [Math]::Min(18, ([string]$Record.Id).Length)))) { $Skipped++; continue }
        $View = $Record.auditData ?? $Record
        if ($null -eq $Prefilter -or $null -eq $View) { $Record; if ($null -ne $EmitFlags) { $EmitFlags.Add($true) }; continue }
        $Rules = $Prefilter.Rules
        $AlertRules = $Prefilter.AlertRules
        $HasMonitor = $Prefilter.HasMonitor
        # A rule can only match a record whose Operation (or UserId) its anchor allows, unless the engine's flattening of an
        # item of that name replaces the record's own.
        $Shadowed = $View.ExtendedProperties.Name -contains 'Operation' -or $View.DeviceProperties.Name -contains 'Operation' -or $View.parameters.Name -contains 'Operation' -or $View.ModifiedProperties.Name -contains 'Operation'
        if ($HasUsers -and -not $Shadowed) {
            foreach ($Field in 'UserId', 'UserKey') {
                if ($View.ExtendedProperties.Name -contains $Field -or $View.DeviceProperties.Name -contains $Field -or $View.parameters.Name -contains $Field -or $View.ModifiedProperties.Name -contains $Field) { $Shadowed = $true }
            }
        }
        if (($Prefilter.Index -or $HasUsers) -and -not $Shadowed) {
            $Operation = [string]$View.Operation
            $Choice = $null
            if (-not $Prefilter.ByOperation.TryGetValue($Operation, [ref]$Choice)) { $Choice = & $Choose $Operation }
            if ($HasUsers) {
                $ForUser = @(foreach ($Field in 'UserId', 'UserKey') {
                        $User = [string]$View.$Field
                        if (-not $User) { continue }
                        $UserEntries = $null
                        if (-not $Prefilter.ByUser.TryGetValue("$Field`n$User", [ref]$UserEntries)) { $UserEntries = & $ChooseUser $Field $User }
                        if ($UserEntries.Count -gt 0) { $UserEntries }
                    })
                if ($ForUser.Count -gt 0) {
                    $BothKey = "$Operation`n$($View.UserId)`n$($View.UserKey)"
                    $Both = $null
                    if (-not $Prefilter.ByBoth.TryGetValue($BothKey, [ref]$Both)) { $Both = & $MakeChoice (@($Choice.Entries) + $ForUser); $Prefilter.ByBoth[$BothKey] = $Both }
                    $Choice = $Both
                }
            }
            $Rules = $Choice.Rules
            $AlertRules = $Choice.AlertRules
            $HasMonitor = $Choice.HasMonitor
        }
        if ($null -ne $EmitFlags) {
            # Only a record the alert rules still want is tested against them; one kept for Account Monitoring alone is not.
            $WantedByAlert = $false
            if ($null -eq $FlagsIn -or $FlagsIn[$At]) {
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
    if ($null -ne $AlertFlags) { $AlertFlags.Value = $EmitFlags.ToArray() }
}
