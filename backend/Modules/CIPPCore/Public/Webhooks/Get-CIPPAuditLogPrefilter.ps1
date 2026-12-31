function Get-CIPPAuditLogPrefilter {
    <#
    .SYNOPSIS
        Decides which raw audit records a tenant's rules could match, so only those are processed; $null keeps every record.
    .DESCRIPTION
        A record is kept unless every rule has a condition that is false on the raw record. Each rule becomes one script
        block of its conditions, each the string Test-CIPPAuditLogRules evaluates (Test-CIPPConditionFilter), so the
        operators behave exactly as they do there. A condition is only tested where the raw record holds the value the
        engine will see:
          - names the engine adds or rewrites (CIPP*, Previous_Value_*, clientip, HasLocationData, AuditRecord) and the
            sub-objects it removes (ExtendedProperties, DeviceProperties, parameters) are never tested, except CIPPActor,
            which is tested as the engine builds it: the record's Actor ids joined with ', ';
          - any other name counts as true on a record whose ExtendedProperties, DeviceProperties, parameters or
            ModifiedProperties hold an item of that Name, because the engine flattens that item over it.
        Each OR group of a rule (Split-CIPPAuditLogConditions) is handled as a rule of its own, as the engine does. A group
        the engine skips (a condition the sanitiser rejects, no non-empty condition, or no anchor from
        Get-CIPPAuditLogRuleAnchor) matches nothing and is left out.

        Needles holds every kept rule's anchor needles, for the blob check in Get-CIPPAuditLogContent; with no rules it is
        empty and every blob is skipped. Index holds each rule anchored on Operation, so Select-CIPPAuditLogCandidate runs a
        record only through the rules its Operation can satisfy; ByOperation memoises that choice per Operation. UserIndex
        holds the rules anchored on UserId instead, chosen by the record's UserId (ByUser); with none, records are chosen by
        Operation alone. Each entry's
        Location is the rule's location conditions (CIPPGeoLocation, CIPPBadRepIP, CIPPHostedIP), or $null when it has
        none, so a record whose every possible rule needs a location its address does not have is dropped before it is
        built; Geo and Gates memoise the addresses and answers. Groups are the rule's needle groups: each positive
        condition on a raw name (eq, like or in) needs that name, and, when its values hold letters, their longest plain
        run of text (for in, one of its values'), somewhere in the record's raw text, so RecordNeedles (up to 64) lets an index rule a record
        out without building it. Thresholds holds the backend-only threshold rules (a Threshold of '{"Count":N,"Minutes":M}' and an
        Operation eq/in anchor): they never match a record on its own, so they are not in Index, but their operations are
        needles, and Push-AuditLogFeedBlobsV3 counts them per identity. Anything unreadable keeps every record.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$TenantFilter,
        # Account Monitoring covers the tenant: the operations it reads are kept as well (Get-CIPPAccountMonitorAnchor).
        [switch]$Monitor
    )

    try {
        # How Test-CIPPAuditLogRules derives them: the time in UTC, as text. A DateTime of kind Local (a time with an offset) is converted, as there.
        $WhenUtc = '$(if ($_.CreationTime -is [datetime]) { $T = $_.CreationTime; if ($T.Kind -eq ''Local'') { $T = $T.ToUniversalTime() } } elseif ($_.CreationTime) { $T = [datetime]::Parse([string]$_.CreationTime, [cultureinfo]::InvariantCulture, ''AssumeUniversal,AdjustToUniversal'') } else { $T = $null }; if ($T) { {0} })'
        $WhenFormat = @{
            CIPPTimeUtc = $WhenUtc.Replace('{0}', '$T.ToString(''HH:mm'', [cultureinfo]::InvariantCulture)')
            CIPPDayUtc  = $WhenUtc.Replace('{0}', '$T.DayOfWeek.ToString()')
            CIPPDateUtc = $WhenUtc.Replace('{0}', '$T.ToString(''yyyy-MM-dd'', [cultureinfo]::InvariantCulture)')
        }
        $Untested = '^(CIPP|Previous_Value_)|^(clientip|HasLocationData|AuditRecord|ExtendedProperties|DeviceProperties|parameters)$'
        $Needles = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        $Rules = [System.Collections.Generic.List[scriptblock]]::new()
        $Index = [System.Collections.Generic.List[object]]::new()
        $UserIndex = [System.Collections.Generic.List[object]]::new()
        $RecordNeedles = [System.Collections.Generic.List[string]]::new()
        $Thresholds = [System.Collections.Generic.List[object]]::new()
        # Text JSON writes as is and every serialiser leaves alone.
        $PlainRun = [regex]'[A-Za-z0-9 ._@:-]{3,}'
        $RuleSet = @(Get-CIPPAuditLogRuleSet -TenantFilter $TenantFilter)
        # Each rule compiles once per task, whatever tenants it covers; a tenant only assembles the rules that apply to it.
        $Memo = $null
        if ($null -ne $script:AuditRuleSetCache) {
            if (-not [object]::ReferenceEquals($script:AuditPrefilterRuleCache.RuleSet, $script:AuditRuleSetCache)) {
                $script:AuditPrefilterRuleCache = @{ RuleSet = $script:AuditRuleSetCache; Rules = @{} }
            }
            $Memo = $script:AuditPrefilterRuleCache.Rules
        }
        foreach ($Rule in $RuleSet) {
            if ($TenantFilter -in $Rule.Excluded.value) { continue }
            $MemoKey = Get-CIPPAuditLogRuleKey -TenantFilter $TenantFilter -Rule $Rule
            $Compiled = if ($null -ne $Memo) { $Memo[$MemoKey] }
            if ($null -eq $Compiled) {
                $Compiled = [pscustomobject]@{ Threshold = $null; Branches = [System.Collections.Generic.List[object]]::new() }
                # The engine's own selection of a rule's conditions, split into its OR groups.
                $Branches = @(Split-CIPPAuditLogConditions -Conditions (Resolve-CIPPAuditLogConditionVariable -TenantFilter $TenantFilter -Conditions ($Rule.Conditions | ConvertFrom-Json | Where-Object { $_.Input.value -ne '' })))
                if ($Rule.Threshold) {
                    # A threshold rule counts the operations of its one group.
                    $Anchor = if ($Branches.Count -eq 1) { Get-CIPPAuditLogRuleAnchor -Conditions $Branches[0].Conditions }
                    if ($null -ne $Anchor -and $Anchor.Field -eq 'Operation') {
                        $Setting = try { [string]$Rule.Threshold | ConvertFrom-Json -ErrorAction Stop } catch { $null }
                        # Counting needs the exact operations, so a like anchor cannot be a threshold rule.
                        # Only the operations Config/AuditLogRepeatedActivityOperations.json lists for the rule's log are counted, as
                        # Invoke-AddAlert allows, so a rule saved before an operation was taken off the list stops counting it.
                        $script:AuditLogCountable ??= Get-Content -Raw -Path (Join-Path $env:CIPPRootPath 'Config/AuditLogRepeatedActivityOperations.json') | ConvertFrom-Json
                        $Countable = @($script:AuditLogCountable.([string]$Rule.LogType))
                        $Operations = [string[]]@(foreach ($Literal in $Anchor.Literals) { if ($Countable -contains $Literal) { $Literal } })
                        if ([int]$Setting.Count -gt 0 -and $Anchor.Patterns.Count -eq 0 -and $Operations.Count -gt 0) {
                            $Compiled.Threshold = [pscustomobject]@{ Rule = $Rule; Operations = $Operations; Count = [int]$Setting.Count; Minutes = [Math]::Min(60, [Math]::Max(10, [int]($Setting.Minutes ?? 20))) }
                        }
                    }
                    $Branches = @()
                }
                # Each OR group is a rule of its own here, as it is in the engine.
                foreach ($Branch in $Branches) {
                    $Conditions = $Branch.Conditions
                    $Terms = [System.Collections.Generic.List[string]]::new()
                    $Anchor = Get-CIPPAuditLogRuleAnchor -Conditions $Conditions
                    if ($null -eq $Anchor) { continue }
                    $Skipped = $false
                    $Count = 0
                    $LocationTerms = [System.Collections.Generic.List[string]]::new()
                    # Each needle group as text; the tenant maps them to bits of its RecordNeedles.
                    $GroupNeedles = [System.Collections.Generic.List[string[]]]::new()
                    foreach ($Condition in $Conditions) {
                        $Sanitized = Test-CIPPConditionFilter -Condition $Condition
                        if ($null -eq $Sanitized) { $Skipped = $true; break }
                        $Count++
                        # The sanitiser allows only [A-Za-z0-9_.] in a label, so the root name is safe inside quotes.
                        $Root = ([string]$Condition.Property.label -split '\.', 2)[0]
                        if ($Root -match '^CIPP(GeoLocation|BadRepIP|HostedIP)$') { $LocationTerms.Add("($Sanitized)") }
                        $Operator = ([string]$Condition.Operator.value).ToLowerInvariant()
                        if ($Root -ne 'Operation' -and $Operator -in 'eq', 'like', 'in' -and ($Root -notmatch $Untested -or $Root -in 'CIPPActor', 'CIPPAddedKeyTypes')) {
                            $Group = [System.Collections.Generic.List[string]]::new()
                            foreach ($Value in @($Condition.Input.value)) {
                                $Longest = ''
                                if ([string]$Value -match '[A-Za-z]') {
                                    foreach ($Run in $PlainRun.Matches(([string]$Value -replace '[*?\[\]]', "`n"))) { if ($Run.Value.Length -gt $Longest.Length) { $Longest = $Run.Value } }
                                }
                                # A value with no usable text leaves the condition without a needle.
                                if (-not $Longest) { $Group.Clear(); break }
                                $Group.Add($Longest.ToLowerInvariant())
                            }
                            if ($Group.Count) { $GroupNeedles.Add($Group.ToArray()) }
                            # The engine only has a value for a raw name the record carries, as a field or as an item's Name.
                            if ($Root -notmatch $Untested -and $Root.Length -ge 3) { $GroupNeedles.Add([string[]]@($Root.ToLowerInvariant())) }
                        }
                        if ($Condition.Property.label -eq 'CIPPActor') {
                            $Sanitized = $Sanitized.Replace('$($_.CIPPActor)', '$(if ($_.Actor) { @(foreach ($ActorEntry in $_.Actor) { [string]$ActorEntry.ID }) -join '', '' } else { $null })')
                        } elseif ($WhenFormat.ContainsKey($Root)) {
                            # The engine derives these from CreationTime, so the raw record answers them too.
                            $Sanitized = $Sanitized.Replace('$($_.' + $Root + ')', $WhenFormat[$Root]).Replace('$_.' + $Root, $WhenFormat[$Root])
                        } elseif ($Root -match $Untested) { continue }
                        $Terms.Add("(($Sanitized) -or `$_.ExtendedProperties.Name -contains '$($Condition.Property.label)' -or `$_.DeviceProperties.Name -contains '$($Condition.Property.label)' -or `$_.parameters.Name -contains '$($Condition.Property.label)' -or `$_.ModifiedProperties.Name -contains '$($Condition.Property.label)')")
                    }
                    if ($Skipped -or $Count -eq 0) { continue }
                    $Compiled.Branches.Add([pscustomobject]@{
                            # The anchor is an Operation, UserId or UserKey condition, which is always tested, so Terms is never empty here.
                            Block        = [scriptblock]::Create($Terms -join ' -and ')
                            Anchor       = $Anchor
                            # As the engine does, a location condition needs location data, which no reserved or unresolved address has.
                            Location     = if ($LocationTerms.Count -gt 0) { [scriptblock]::Create('$_.HasLocationData -eq $true -and ' + ($LocationTerms -join ' -and ')) }
                            GroupNeedles = $GroupNeedles.ToArray()
                        })
                }
                if ($null -ne $Memo) { $Memo[$MemoKey] = $Compiled }
            }
            if ($Compiled.Threshold) {
                foreach ($Literal in $Compiled.Threshold.Operations) { [void]$Needles.Add('"Operation":"' + $Literal) }
                $Thresholds.Add($Compiled.Threshold)
            }
            foreach ($Branch in $Compiled.Branches) {
                foreach ($Needle in $Branch.Anchor.Needles) { [void]$Needles.Add($Needle) }
                $Rules.Add($Branch.Block)
                $Groups = [System.Collections.Generic.List[uint64]]::new()
                foreach ($GroupText in $Branch.GroupNeedles) {
                    # Up to 64 needles a tenant; a group with one that does not fit is left out, so it rules nothing out.
                    $Group = [uint64]0
                    foreach ($Text in $GroupText) {
                        $At = $RecordNeedles.IndexOf($Text)
                        if ($At -lt 0 -and $RecordNeedles.Count -lt 64) { $RecordNeedles.Add($Text); $At = $RecordNeedles.Count - 1 }
                        if ($At -lt 0) { $Group = 0; break }
                        $Group = $Group -bor ([uint64]1 -shl $At)
                    }
                    if ($Group) { $Groups.Add($Group) }
                }
                $Entry = [pscustomobject]@{ Rule = $Branch.Block; Field = $Branch.Anchor.Field; Literals = $Branch.Anchor.Literals; Patterns = $Branch.Anchor.Patterns; Location = $Branch.Location; Groups = $Groups.ToArray() }
                if ($Branch.Anchor.Field -ne 'Operation') { $UserIndex.Add($Entry) } else { $Index.Add($Entry) }
            }
        }
        $AlertRules = $Rules.ToArray()
        if ($Monitor) {
            $MonitorAnchor = Get-CIPPAccountMonitorAnchor
            foreach ($Needle in $MonitorAnchor.Needles) { [void]$Needles.Add($Needle) }
            $Keep = { $true }
            $Rules.Add($Keep)
            $Index.Add([pscustomobject]@{ Rule = $Keep; Literals = $MonitorAnchor.Literals; Patterns = $MonitorAnchor.Patterns; Location = $null; Groups = @(); Monitor = $true })
        }
        [pscustomobject]@{
            Rules       = $Rules.ToArray()
            # The rules of the alert rules alone, and whether Account Monitoring also reads the records: a record kept for
            # Account Monitoring only does not go to the alert engine.
            AlertRules  = $AlertRules
            HasMonitor  = [bool]$Monitor
            Needles     = @($Needles)
            RecordNeedles = $RecordNeedles.ToArray()
            Thresholds  = $Thresholds.ToArray()
            Index       = $Index.ToArray()
            UserIndex   = $UserIndex.ToArray()
            # "<field>`n<value>" (UserId or UserKey) -> the UserIndex entries a record with it can match; "<operation>`n<user>`n<key>"
            # -> the entries of all, filled by Select-CIPPAuditLogCandidate when the tenant has rules anchored on UserId or UserKey.
            ByUser      = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::InvariantCultureIgnoreCase)
            ByBoth      = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::InvariantCultureIgnoreCase)
            # Operation -> the Index entries a record with that Operation can match, and whether every one of them needs a
            # location, filled by Select-CIPPAuditLogCandidate.
            ByOperation = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::InvariantCultureIgnoreCase)
            # Operation -> which consumer reads a record with it: an alert rule (Alert), Account Monitoring (Monitor).
            Route       = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::InvariantCultureIgnoreCase)
            # Normalised address -> what the engine will see of its location ($null for none); "<operation>`n<address>" -> kept.
            Geo         = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::OrdinalIgnoreCase)
            Gates       = [System.Collections.Generic.Dictionary[string, bool]]::new([System.StringComparer]::OrdinalIgnoreCase)
            # "<operation>`n<needle mask>" -> the entries a record with that Operation and text can match.
            Masked      = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::InvariantCultureIgnoreCase)
        }
    } catch {
        Write-Information "Audit log prefilter for $TenantFilter could not be built, keeping every record: $($_.Exception.Message)"
        $null
    }
}
