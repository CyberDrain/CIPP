function Set-CIPPDBCacheDefenderThreats {
    <#
    .SYNOPSIS
        Caches what Defender Antivirus reported on Intune computers, and a 30 day summary of it.

    .DESCRIPTION
        Reads the Intune Malware export submitted earlier and merges it into DefenderThreats, one row
        per computer and threat with the days it was detected, kept for 60 days. Intune holds only the
        newest detection of a threat (InitialDetectionDateTime moves to it), so the earlier rows are
        what let a month be compared with the one before. DefenderThreatSummary holds the ready rows
        of the Report Builder "Defender threats" table. Stores no user, file or path.

    .PARAMETER TenantFilter
        The tenant to cache Defender threats for.

    .PARAMETER QueueId
        Optional queue ID for progress tracking.

    .PARAMETER WaitForExport
        Keep polling until Intune has finished the export instead of leaving it for the next run.
        Set for an on-demand sync, where nothing else comes back to read the export for hours.
        Throws when the export is not cached, so the sync's queue does not report a success that
        changed nothing.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$TenantFilter,
        [string]$QueueId,
        [switch]$WaitForExport,
        # Intune takes 2-4 minutes even for an empty export
        [int]$WaitSeconds = 480,
        [int]$PollSeconds = 20
    )

    $Export = $null
    try {
        # Add-CIPPDbItem writes under the default domain, so an ID-based sync must read history there too.
        if ($TenantFilter -match '^[0-9a-f]{8}-([0-9a-f]{4}-){3}[0-9a-f]{12}$') {
            $Domain = @(Get-Tenants -TenantFilter $TenantFilter -IncludeErrors -ErrorAction Stop)[0].defaultDomainName
            if (-not $Domain) { throw "Could not resolve the default domain for tenant $TenantFilter" }
            $TenantFilter = $Domain
        }

        # The first call submits the export when none is pending; the later ones poll it
        $Export = Get-CIPPIntuneReportExportJob -TenantFilter $TenantFilter -ReportName 'Malware'
        if ($WaitForExport) {
            $Deadline = [datetime]::UtcNow.AddSeconds($WaitSeconds)
            while (-not $Export -and [datetime]::UtcNow -lt $Deadline) {
                Start-Sleep -Seconds $PollSeconds
                $Export = Get-CIPPIntuneReportExportJob -TenantFilter $TenantFilter -ReportName 'Malware'
            }
            if (-not $Export) { throw "Intune had not finished the export after $WaitSeconds seconds. Sync again in a few minutes to read it." }
        }
        if (-not $Export) { return }

        $Invariant = [cultureinfo]::InvariantCulture
        $Today = [datetime]::UtcNow.Date
        $TodayText = $Today.ToString('yyyy-MM-dd', $Invariant)
        $ListedFrom = $Today.AddDays(-7).ToString('yyyy-MM-dd', $Invariant)
        $RecentFrom = $Today.AddDays(-29).ToString('yyyy-MM-dd', $Invariant)
        $KeepFrom = $Today.AddDays(-59).ToString('yyyy-MM-dd', $Invariant)

        $KindCodes = @{
            'Ransomware'                 = 50
            'Trojan'                     = 4, 7, 8, 26, 29, 36, 37, 38, 39, 40
            'Virus or worm'              = 5, 42
            'Spyware or password theft'  = 2, 3, 10
            'Unwanted software'          = 1, 11, 12, 13, 14, 15, 19, 21, 22, 23, 24, 27, 31, 49
            'Backdoor'                   = 6
            'Exploit'                    = 16, 28, 30
            'Hacking tool'               = 17, 18, 25, 32, 33, 34
            'Suspicious behaviour'       = 46
        }
        $KindByCode = @{}
        foreach ($Kind in $KindCodes.Keys) { foreach ($Code in $KindCodes[$Kind]) { $KindByCode[$Code] = $Kind } }
        $SeverityNames = @{ 1 = 'Low'; 2 = 'Moderate'; 4 = 'High'; 5 = 'Severe' }
        # Intune State codes that are dealt with. Any other code, known or not, still needs attention
        $ClosedStates = 5, 6, 7, 8, 9, 10
        $AllowedState = 9

        # A failed read must stop the run: an empty result would overwrite the history
        $Table = Get-CippTable -tablename 'CippReportingDB'
        $Partition = "PartitionKey eq '{0}'" -f (ConvertTo-CIPPODataFilterValue -Value $TenantFilter -Type String)

        $Previous = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::OrdinalIgnoreCase)
        Get-CIPPAzDataTableEntity @Table -Filter "$Partition and RowKey ge 'DefenderThreats-' and RowKey lt 'DefenderThreats.'" -Property PartitionKey, RowKey, Data -Stream -ErrorAction Stop | & { process {
                if (-not $_.Data) { return }
                $Stored = [CIPP.CippJson]::ConvertFromJson($_.Data)
                $Previous[[string]$Stored.id] = $Stored
            } }

        $Records = Get-CIPPAzDataTableEntity @Table -Filter "$Partition and RowKey eq 'DefenderThreatSummary-99'" -ErrorAction Stop
        $Kept = if ($Records.Data) { [CIPP.CippJson]::ConvertFromJson($Records.Data) }
        $RecordsStart = if ($Kept) { [datetime]::ParseExact($Kept.recordsStart, 'yyyy-MM-dd', $Invariant) } else { $Today }

        $Coverage = @{ Windows = 0; Protected = 0 }
        # The days a computer reported protection on, not the days CIPP looked
        $MeasuredDates = [System.Collections.Generic.SortedSet[string]]::new([System.StringComparer]::Ordinal)
        foreach ($Date in $Kept.measuredDates) { if ($Date -ge $KeepFrom) { $null = $MeasuredDates.Add($Date) } }
        $ReportedSince = [datetime]::UtcNow.AddDays(-30)
        $DeviceFields = [string[]]@('operatingSystem', 'windowsProtectionState.realTimeProtectionEnabled', 'windowsProtectionState.lastReportedDateTime')
        Get-CIPPAzDataTableEntity @Table -Filter "$Partition and RowKey ge 'ManagedDeviceProtectionStates-' and RowKey lt 'ManagedDeviceProtectionStates.'" -Property PartitionKey, RowKey, Data -Stream -ErrorAction Stop | & { process {
                if (-not $_.Data) { return }
                $Device = [CIPP.CippJson]::ConvertFromJson($_.Data, $DeviceFields)
                if ($Device.operatingSystem -ne 'Windows') { return }
                $Coverage.Windows++
                $State = $Device.windowsProtectionState
                if ($State.realTimeProtectionEnabled -ne $true -or -not $State.lastReportedDateTime) { return }
                $Reported = ([datetime]$State.lastReportedDateTime).ToUniversalTime()
                if ($Reported -lt $ReportedSince) { return }
                $Coverage.Protected++
                $null = $MeasuredDates.Add($Reported.ToString('yyyy-MM-dd', $Invariant))
            } }

        $Threats = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::OrdinalIgnoreCase)
        Get-CIPPIntuneReportExportRows -Url $Export.Url | & { process {
                if (-not $_.DeviceId -or -not $_.MalwareId) { return }

                $Number = 0
                $Category = if ([int]::TryParse([string]$_.MalwareCategory, [ref]$Number)) { $Number } else { -1 }
                # Attack surface reduction rules are listed as threats, and the report says it does not count them
                if ($Category -eq 51) { return }
                $Severity = if ([int]::TryParse([string]$_.Severity, [ref]$Number)) { $Number } else { -1 }
                $State = if ([int]::TryParse([string]$_.State, [ref]$Number)) { $Number } else { -1 }
                $Count = if ([int]::TryParse([string]$_.DetectionCount, [ref]$Number)) { $Number } else { 1 }

                $Parsed = [datetimeoffset]::MinValue
                $Initial = if ([datetimeoffset]::TryParse([string]$_.InitialDetectionDateTime, $Invariant, 'AssumeUniversal', [ref]$Parsed)) { $Parsed.UtcDateTime }
                $Changed = if ([datetimeoffset]::TryParse([string]$_.LastStateChangeDateTime, $Invariant, 'AssumeUniversal', [ref]$Parsed)) { $Parsed.UtcDateTime }

                $Id = "$($_.DeviceId)_$($_.MalwareId)"
                $Was = $Previous[$Id]
                $Threat = $Threats[$Id]
                if (-not $Threat) {
                    $Threat = $Threats[$Id] = @{ LastListed = $TodayText; Dates = [System.Collections.Generic.SortedSet[string]]::new([System.StringComparer]::Ordinal) }
                    foreach ($Date in $Was.detectionDates) { $null = $Threat.Dates.Add($Date) }
                }

                # InitialDetectionDateTime is the newest detection. The last state change may be a restart: it needs a rise in count
                $Moved = $Initial -and (-not $Was -or $Initial -gt $Was.initialDetectionDateTime)
                if ($Moved) {
                    $null = $Threat.Dates.Add($Initial.ToString('yyyy-MM-dd', $Invariant))
                } elseif ($Changed -and $Was -and $Count -gt $Was.detectionCount) {
                    $null = $Threat.Dates.Add($Changed.ToString('yyyy-MM-dd', $Invariant))
                }
                $Open = $State -notin $ClosedStates

                if (-not $Threat.DeviceId -or $Changed -ge $Threat.Changed) {
                    $Threat.DeviceId = $_.DeviceId
                    $Threat.DeviceName = $_.DeviceName
                    $Threat.ThreatId = [string]$_.MalwareId
                    $Threat.ThreatName = $_.MalwareName
                    $Threat.Changed = $Changed
                    $Threat.Category = $Category
                    $Threat.Severity = $Severity
                    $Threat.State = $State
                }
                if ($Initial -gt $Threat.Initial) { $Threat.Initial = $Initial }
                if ($Count -gt $Threat.Detections) { $Threat.Detections = $Count }
                if ($Open) { $Threat.Open = $true }
                if ($State -eq $AllowedState) { $Threat.Allowed = $true }
            } }

        # Intune can leave a row out of one export and list it again in the next, so a record it no longer lists
        # keeps its state for a week. Its dates stay until they age out
        foreach ($Was in $Previous.Values) {
            if ($Threats.ContainsKey($Was.id)) { continue }
            $Lately = $Was.lastListed -ge $ListedFrom
            $Threats[$Was.id] = @{
                Was = $Was; Dates = $Was.detectionDates; Category = $Was.category; Severity = $Was.severity
                Open = $Lately -and $Was.state -notin $ClosedStates; Allowed = $Lately -and $Was.state -eq $AllowedState
            }
        }

        $Totals = [int[]]::new(3)
        $Allowed = 0
        $ByKind = [System.Collections.Generic.SortedDictionary[string, int[]]]::new([System.StringComparer]::Ordinal)
        $Devices = @([System.Collections.Generic.HashSet[string]]::new(), [System.Collections.Generic.HashSet[string]]::new(), [System.Collections.Generic.HashSet[string]]::new())

        $History = @(foreach ($Id in $Threats.Keys) {
                $Threat = $Threats[$Id]
                $Dates = [string[]]@(foreach ($Date in $Threat.Dates) { if ($Date -ge $KeepFrom) { $Date } })
                if (-not $Dates.Count -and -not $Threat.Open -and -not $Threat.Allowed) { continue }

                $Stored = if ($Threat.Was) {
                    $Threat.Was.detectionDates = $Dates
                    $Threat.Was
                } else {
                    [pscustomobject]@{
                        id                       = $Id
                        deviceId                 = $Threat.DeviceId
                        deviceName               = $Threat.DeviceName
                        threatId                 = $Threat.ThreatId
                        threatName               = $Threat.ThreatName
                        category                 = $Threat.Category
                        severity                 = $Threat.Severity
                        state                    = $Threat.State
                        detectionCount           = $Threat.Detections
                        initialDetectionDateTime = $Threat.Initial ? $Threat.Initial.ToString('o') : $null
                        lastStateChangeDateTime  = $Threat.Changed ? $Threat.Changed.ToString('o') : $null
                        detectionDates           = $Dates
                        lastListed               = $Threat.LastListed
                    }
                }

                # A pair counts once in each period, however often it was found
                $In = @(
                    $Dates.Count -and $Dates[-1] -ge $RecentFrom
                    $Dates.Count -and $Dates[0] -lt $RecentFrom
                    [bool]$Threat.Open
                )
                $SeverityName = $SeverityNames[[int]$Threat.Severity] ?? 'Unknown'
                $SeverityOrder = $SeverityNames.ContainsKey([int]$Threat.Severity) ? 9 - $Threat.Severity : 9
                $Key = "$SeverityOrder|$($KindByCode[[int]$Threat.Category] ?? 'Other threat')|$SeverityName"
                $KindCount = $null
                if (-not $ByKind.TryGetValue($Key, [ref]$KindCount)) { $KindCount = $ByKind[$Key] = [int[]]::new(3) }
                foreach ($Period in 0, 1, 2) {
                    if (-not $In[$Period]) { continue }
                    $Totals[$Period]++
                    $KindCount[$Period]++
                    $null = $Devices[$Period].Add($Stored.deviceId)
                }
                if ($Threat.Allowed) { $Allowed++ }
                $Stored
            })

        # With no computer reporting protection in a period, a zero means nothing was looked at
        $Zero = $Coverage.Protected ? 0 : 'Not measured'
        $ZeroBefore = ($MeasuredDates.Count -and $MeasuredDates.Min -lt $RecentFrom) ? 0 : 'Not measured'
        # The period before is complete only once CIPP has kept records for 60 days
        $Compare = ($Today - $RecordsStart).Days -ge 60
        $AsOf = $Today.ToString('d MMM yyyy', $Invariant)

        $Lines = @(
            @{ id = '01'; what = "Threats found (30 days to $AsOf)"; severity = ''; counts = $Totals }
            $Index = 10
            foreach ($Key in $ByKind.Keys) {
                $Counts = $ByKind[$Key]
                if (-not ($Counts[0] -or $Counts[2] -or ($Compare -and $Counts[1]))) { continue }
                $null, $Kind, $SeverityName = $Key.Split('|')
                @{ id = "$Index"; what = $Kind; severity = $SeverityName; counts = $Counts }
                $Index++
            }
            if ($Allowed) { @{ id = '80'; what = 'Allowed threats (not counted as open)'; severity = ''; counts = 0, 0, $Allowed; nowOnly = $true } }
            @{ id = '90'; what = 'Computers with a threat'; severity = ''; counts = @($Devices[0].Count, $Devices[1].Count, $Devices[2].Count) }
        )

        $Summary = @(
            foreach ($Line in $Lines) {
                [pscustomobject]@{
                    id       = $Line.id
                    what     = $Line.what
                    severity = $Line.severity
                    last30   = $Line.nowOnly ? '' : ($Line.counts[0] ? $Line.counts[0] : $Zero)
                    before30 = $Line.nowOnly ? '' : ($Compare ? ($Line.counts[1] ? $Line.counts[1] : $ZeroBefore) : 'Not recorded yet')
                    open     = $Line.counts[2] ? $Line.counts[2] : $Zero
                }
            }
            $Protection = if ($Coverage.Windows) {
                "Defender real-time protection on: $($Coverage.Protected) of $($Coverage.Windows) computers"
            } else {
                'Defender real-time protection: not reported'
            }
            [pscustomobject]@{ id = '95'; what = $Protection; severity = ''; last30 = ''; before30 = ''; open = '' }
            $From = $RecordsStart.ToString('d MMM yyyy', $Invariant)
            [pscustomobject]@{ id = '99'; what = "Records from $From to $AsOf"; severity = ''; last30 = ''; before30 = ''; open = ''; recordsStart = $RecordsStart.ToString('yyyy-MM-dd', $Invariant); measuredDates = [string[]]@($MeasuredDates) }
        )

        # A manual sync and the nightly run can read the same export. Neither should clean up the other's rows.
        Add-CIPPDbItem -TenantFilter $TenantFilter -Type 'DefenderThreats' -Data $History -RunId $Export.JobId -AddCount -ClearOnEmpty
        Add-CIPPDbItem -TenantFilter $TenantFilter -Type 'DefenderThreatSummary' -Data $Summary -RunId $Export.JobId -AddCount -ClearOnEmpty
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message "Cached $($History.Count) Defender threat records from export $($Export.JobId)" -sev Info
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message "Failed to cache Defender threats: $($ErrorMessage.NormalizedError)" -sev Error -LogData $ErrorMessage
        throw
    } finally {
        if ($Export) {
            $JobsTable = Get-CIPPTable -tablename 'IntuneReportJobs'
            Remove-CIPPAzDataTableEntity @JobsTable -Entity $Export.Row -Force -ErrorAction SilentlyContinue
        }
    }
}
