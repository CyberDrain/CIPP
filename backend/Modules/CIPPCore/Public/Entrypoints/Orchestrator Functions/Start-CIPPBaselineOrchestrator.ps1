function Start-CIPPBaselineOrchestrator {
    <#
    .SYNOPSIS
        Starts a baseline run: graduation, work-item resolution, one durable job per pair.
    .DESCRIPTION
        The scheduled (12h) baseline entry point, also called directly by ExecBaselineRun for
        on-demand run/compare/oneoff (manual runs carry -Force, so remediation writes even
        when the pre-check shows no drift). Evaluates stage graduations first, then resolves
        the effective (tenant, standard instance) work items from the deltas and fans them
        out, each item its own activity (Push-CIPPBaselineStandard).
        A run that can write deploys the prerequisites other standards look up by name
        (groups, audiences, assignment filters) first. The cache refresh after them starts
        everything else by calling back here with -AfterPrerequisites. Compares write
        nothing and run as one wave.
        The per-tenant license gate lives in the engine (parallel, off the HTTP path), not
        here. No deltas = no-op; scheduled runs are skipped while the Baselines flag is off.
    .FUNCTIONALITY
        Entrypoint
    #>
    [CmdletBinding()]
    param(
        $TenantFilter,
        $StandardName,
        $TemplateId,
        [ValidateSet('run', 'compare', 'oneoff')]$Mode = 'run',
        $TriggeredBy = 'schedule',
        [switch]$Force,
        # Return the queued count together with the QueueId, so the caller can follow the run.
        [switch]$PassThru,
        # Set only by the refresh after the prerequisites, with the run it continues
        [switch]$AfterPrerequisites,
        $RunId,
        $QueueId,
        $RunName
    )

    # The host scheduler fires every CIPPTimers.json entry regardless of feature flags, so the
    # scheduled run gates itself: while Baselines is disabled the classic engine owns the
    # tenants. Manual runs (ExecBaselineRun) are not gated.
    if ($TriggeredBy -eq 'schedule') {
        $BaselinesFlag = $(try { Get-CIPPFeatureFlag -Id 'Baselines' } catch { $null })
        if ($BaselinesFlag.Enabled -ne $true) {
            Write-Information 'Start-CIPPBaselineOrchestrator: skipped the scheduled baseline run - the Baselines feature is disabled.'
            return ($PassThru ? [pscustomobject]@{ Queued = 0; QueueId = $null } : 0)
        }
    }

    # A scoped on-demand run should not advance rollouts; the scheduled run does.
    if ($TriggeredBy -eq 'schedule' -and -not $AfterPrerequisites) {
        try { $null = Invoke-CIPPBaselineGraduation } catch { Write-LogMessage -API 'Baselines' -message "Baseline graduation evaluation failed: $($_.Exception.Message)" -Sev 'Error' }
    }

    # The run scope may arrive as a tenant group (the selector sends the group ID) -
    # expand it to the member domains. 'AllTenants'/'allTenants' means no filter at all.
    if ($TenantFilter -in @('AllTenants', 'allTenants')) { $TenantFilter = $null }
    if ($TenantFilter -and -not $AfterPrerequisites) {
        try {
            $ScopeGroup = Get-TenantGroups | Where-Object { $_.Id -eq $TenantFilter -or $_.Name -eq $TenantFilter } | Select-Object -First 1
            if ($ScopeGroup) { $TenantFilter = @($ScopeGroup.Members.defaultDomainName) }
        } catch {
            Write-Information "Start-CIPPBaselineOrchestrator: tenant group lookup failed: $($_.Exception.Message)"
        }
    }

    # Expired tenant overrides are removed before resolving, so the baselines they replaced apply again.
    if (-not $AfterPrerequisites) {
        try {
            $DeltaTable = Get-CippTable -tablename 'Baselines'
            $Now = [datetimeoffset]::UtcNow.ToUnixTimeSeconds()
            $ExpiredOverrides = @(Get-CIPPAzDataTableEntity @DeltaTable -Filter "PartitionKey eq 'standardItem' and templateId eq '' and scope eq 'tenant'").Where({ "$($_.expires)" -match '^\d+$' -and [int64]$_.expires -le $Now })
            if ($ExpiredOverrides.Count -gt 0) {
                Remove-CIPPAzDataTableEntity -Force @DeltaTable -Entity @($ExpiredOverrides)
                $TenantLookup = Get-CIPPTenantLookup
                foreach ($Override in $ExpiredOverrides) {
                    $OverrideTenant = $TenantLookup["$($Override.scopeId)"].defaultDomainName ?? "$($Override.scopeId)"
                    $null = Add-CIPPBaselineHistoryEvent -TenantFilter $OverrideTenant -Standard $Override.standardName -Mode 'triage' -TriggeredBy 'CIPP' -Outcome 'Override Expired' -Detail "The tenant override expired - the standard falls back to the inherited configuration. It was set by $($Override.updatedBy): $($Override.reason)"
                    Write-LogMessage -API 'Baselines' -tenant $OverrideTenant -message "The tenant override of $($Override.standardName) expired and was removed." -Sev 'Info'
                }
            }
        } catch {
            Write-LogMessage -API 'Baselines' -message "Failed to remove expired tenant overrides: $($_.Exception.Message)" -Sev 'Error'
        }
    }

    # A manual run by a tenant-restricted role only reaches the tenants that role allows.
    $WorkItems = @(Get-CIPPBaselineWorkItems -TenantFilter $TenantFilter -StandardName $StandardName -TemplateId $TemplateId | Select-CippAllowedTenantData -TenantProperty 'TenantFilter')

    # Scheduled full runs reconcile the resolved store: rows for pairs nothing resolves
    # anymore (standard removed from its baseline, tenant unassigned, override deleted)
    # are cleared so the alignment view never shows stale standards.
    if ($TriggeredBy -eq 'schedule' -and -not ($TenantFilter -or $StandardName -or $TemplateId -or $AfterPrerequisites)) {
        try {
            $ResolvedTable = Get-CippTable -tablename 'BaselineAlignment'
            $ResolvedKeys = @{}
            foreach ($Item in $WorkItems) { $ResolvedKeys[('{0}|{1}' -f $Item.TenantFilter, $Item.Standard)] = $true }
            # One row per (tenant, standard): RowKey is the sanitized standard name.
            # Legacy '<standard>-<templateId>' rows migrate their newest state into the
            # canonical key (preserving triage metadata); pairs nothing resolves anymore
            # are cleared entirely.
            $Orphans = [System.Collections.Generic.List[object]]::new()
            $AllResolved = @(Get-CIPPAzDataTableEntity @ResolvedTable)
            foreach ($Pair in ($AllResolved | Group-Object -Property { '{0}|{1}' -f $_.PartitionKey, $_.StandardName })) {
                if (-not $ResolvedKeys.ContainsKey($Pair.Name)) {
                    foreach ($Row in $Pair.Group) { $Orphans.Add($Row) }
                    continue
                }
                $CanonicalKey = "$($Pair.Group[0].StandardName)" -replace '#', '~'
                $Legacy = @($Pair.Group | Where-Object { $_.RowKey -ne $CanonicalKey })
                if ($Legacy.Count -eq 0) { continue }
                if (@($Pair.Group | Where-Object { $_.RowKey -eq $CanonicalKey }).Count -eq 0) {
                    $Newest = $Legacy | Sort-Object -Property { [int64]($_.LastRun ?? 0) } -Descending | Select-Object -First 1
                    $Migrated = @{}
                    foreach ($Prop in $Newest.PSObject.Properties) {
                        if ($Prop.Name -in @('ETag', 'Timestamp', 'OriginalEntityId')) { continue }
                        $Migrated[$Prop.Name] = $Prop.Value
                    }
                    $Migrated['RowKey'] = $CanonicalKey
                    Add-CIPPAzDataTableEntity @ResolvedTable -Entity $Migrated -Force
                }
                foreach ($Row in $Legacy) { $Orphans.Add($Row) }
            }
            if ($Orphans.Count -gt 0) { Remove-CIPPAzDataTableEntity -Force @ResolvedTable -Entity @($Orphans) }
        } catch {
            Write-Information "Baseline resolved-store reconciliation skipped: $($_.Exception.Message)"
        }
    }

    # 'Disable Scheduled Runs' baselines only execute when an operator runs them. The
    # filter sits AFTER the reconciliation above on purpose: their (tenant, standard)
    # pairs still resolve, so their rows never read as orphans and never get cleaned.
    if ($TriggeredBy -eq 'schedule') {
        $WorkItems = @($WorkItems | Where-Object { -not $_.DisableScheduledRuns })
    }

    # CA templates share named locations: deploy them one at a time per tenant, never beside another CA run for that tenant.
    $CAStandard = if ($Mode -ne 'compare') { 'ConditionalAccessTemplate' }
    if ($CAStandard -and $env:CIPPNG -eq 'true') {
        $BusyTenants = @($WorkItems.Where({ $_.BaseName -eq $CAStandard }).TenantFilter | Select-Object -Unique).Where({ [Craft.Services.OrchestratorBridge]::IsRunActive("BaselineCA_$_") })
        if ($BusyTenants.Count -gt 0) {
            $BusyMessage = "A Conditional Access deployment is already running for $($BusyTenants -join ', '). Try again once it finishes."
            $WorkItems = @($WorkItems.Where({ $_.BaseName -ne $CAStandard -or $_.TenantFilter -notin $BusyTenants }))
            if ($WorkItems.Count -eq 0) { throw [System.ArgumentException]::new($BusyMessage) }
            Write-LogMessage -API 'Baselines' -message $BusyMessage -Sev 'Warning'
        }
    }

    # What other standards look up by name is deployed before everything else
    $Prerequisites = if ($Mode -ne 'compare') { @('GroupTemplate', 'AudienceTemplate', 'AssignmentFilterTemplate') } else { @() }
    $Later = @($WorkItems.Where({ $_.BaseName -notin $Prerequisites }))
    $RunItems = if ($AfterPrerequisites) { $Later } else { @($WorkItems.Where({ $_.BaseName -in $Prerequisites })) }
    $HasLater = -not $AfterPrerequisites -and $RunItems.Count -gt 0 -and $Later.Count -gt 0
    if ($RunItems.Count -eq 0) { $RunItems = $Later }
    $Total = $AfterPrerequisites ? $Later.Count : $WorkItems.Count
    if ($RunItems.Count -eq 0) {
        Write-Information 'Start-CIPPBaselineOrchestrator: no baseline work items resolved - nothing to do.'
        return ($PassThru ? [pscustomobject]@{ Queued = 0; QueueId = $null } : 0)
    }

    # A manual run is named after the checks it covers, so clicking the same fix again while it runs is refused instead of queuing it twice.
    $ManualRunName = $RunName
    if (-not $AfterPrerequisites -and $TriggeredBy -notin @('schedule', 'verification') -and $env:CIPPNG -eq 'true') {
        $ScopeKeys = [System.Collections.Generic.List[string]]::new()
        foreach ($Item in $WorkItems) {
            if ($Item.BaseName -ne $CAStandard) { $ScopeKeys.Add(('{0}|{1}' -f $Item.TenantFilter, $Item.Standard)) }
        }
        if ($ScopeKeys.Count -gt 0) {
            $ScopeKeys.Sort([System.StringComparer]::OrdinalIgnoreCase)
            $ScopeHash = [System.Convert]::ToHexString([System.Security.Cryptography.SHA256]::HashData([System.Text.Encoding]::UTF8.GetBytes(($ScopeKeys -join ';'))))
            $ManualRunName = 'BaselineRun_{0}_{1}' -f $Mode, $ScopeHash.Substring(0, 16)
            if (@('', '_Prerequisites').Where({ [Craft.Services.OrchestratorBridge]::IsRunActive("$ManualRunName$_") }).Count -gt 0) {
                throw [System.ArgumentException]::new('This baseline run is already in progress. Follow it in the run tracker and try again once it finishes.')
            }
        }
    }

    # One RunId for the whole orchestration: every log line, history row and queue entry
    # carries it, so a run is traceable end to end. The ambient context stamps the
    # BaselineRunId column onto every log row this invocation writes.
    if (-not $RunId) { $RunId = [string](New-Guid).Guid }
    Set-CippBaselineRunContext -RunId $RunId

    # Licensing is NOT checked here: the engine gates each (tenant, standard) itself,
    # writing the License Missing row (oneoff bypasses the gate). Doing it in the starter
    # meant one sequential capability lookup per tenant inside the HTTP request - on a
    # large fleet with a cold capability cache, Run Baseline Now took minutes to respond.
    # Reference tags the queue entry so the frontend run tracker can discover the
    # latest baseline run without knowing its id.
    if (-not $QueueId) { $QueueId = (New-CippQueueEntry -Name "Baseline $Mode ($Total checks) - Run $RunId" -Reference 'BaselineRun' -TotalTasks $Total).RowKey }
    # The first item of each tenant carries the tenant's check count, so its worker writes the
    # one "started" line for that tenant; after the prerequisites, only tenants that had none still owe it.
    $TenantChecks = @{}
    foreach ($Item in $WorkItems) { $TenantChecks[$Item.TenantFilter] = 1 + [int]$TenantChecks[$Item.TenantFilter] }
    if ($AfterPrerequisites) { foreach ($Item in $WorkItems) { if ($Item.BaseName -in $Prerequisites) { $TenantChecks[$Item.TenantFilter] = $null } } }
    $Batch = foreach ($Item in $RunItems) {
        [PSCustomObject]@{
            FunctionName  = 'CIPPBaselineStandard'
            Item          = $Item
            Mode          = $Mode
            TriggeredBy   = $TriggeredBy
            Force         = [bool]$Force
            RunId         = $RunId
            QueueId       = $QueueId
            QueueName     = ('{0} - {1}' -f $Item.Standard, $Item.TenantFilter)
            RunCheckCount = $TenantChecks[$Item.TenantFilter]
        }
        $TenantChecks[$Item.TenantFilter] = $null
    }

    $PostParameters = @{ RunId = $RunId }
    if ($HasLater) {
        # The refresh after the prerequisites calls back with these. It runs with no signed-in user
        # to narrow tenants by, so it gets the tenants this caller's later checks are for.
        $PostParameters.Next = @{
            TenantFilter = @($Later.TenantFilter | Select-Object -Unique)
            StandardName = $StandardName
            TemplateId   = $TemplateId
            Mode         = $Mode
            TriggeredBy  = $TriggeredBy
            Force        = [bool]$Force
            RunId        = $RunId
            QueueId      = $QueueId
            RunName      = $ManualRunName
        }
    }

    # One run for everything else (empty group key), one per tenant for its CA templates.
    foreach ($Group in ($Batch | Group-Object -Property { if ($_.Item.BaseName -eq $CAStandard) { $_.Item.TenantFilter } })) {
        $IsCA = [bool]$Group.Name
        $null = Start-CIPPOrchestrator -InputObject ([PSCustomObject]@{
                Batch            = @($Group.Group)
                OrchestratorName = $IsCA ? "BaselineCA_$($Group.Name)" : ('{0}{1}' -f ($ManualRunName ?? "BaselineRun_$Mode"), ($HasLater ? '_Prerequisites' : ''))
                SkipLog          = $false
                # Right under the audit log pipeline (P2) and ahead of the default 4: a drift
                # check racing a fleet-wide report sweep must not sit behind it for hours, and
                # remediation doubly so.
                Priority         = 3
                MaxConcurrency   = $IsCA ? 1 : 0
                AllowCollision   = -not ($IsCA -or $ManualRunName)
                # After every check has run, refresh ONLY the caches remediations wrote to -
                # otherwise the next run re-reads stale data and re-detects fixed drift.
                PostExecution    = @{
                    FunctionName = 'CIPPBaselineCacheRefresh'
                    Parameters   = $PostParameters
                }
            })
    }
    if (-not $AfterPrerequisites) {
        Write-LogMessage -API 'Baselines' -message "Baseline $Mode started by ${TriggeredBy}: $Total (tenant, standard) checks queued - Run $RunId" -Sev 'Info'
    }

    Set-CippBaselineRunContext -RunId $null
    if ($PassThru) { return [pscustomobject]@{ Queued = $Total; QueueId = $QueueId } }
    return $Total
}
