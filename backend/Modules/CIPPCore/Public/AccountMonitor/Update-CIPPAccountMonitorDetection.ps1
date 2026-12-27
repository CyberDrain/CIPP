function Update-CIPPAccountMonitorDetection {
    <#
    .SYNOPSIS
        Turns new Account Monitoring hits into detections, and starts a BEC case or remediation at the levels set.
    .DESCRIPTION
        One detection per account per window. Each rule counts once; hits on a baseline still being learned are
        listed and add no points. An account is flagged on a strong rule, or on two different rules.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding(SupportsShouldProcess = $true)]
    param(
        [Parameter(Mandatory = $true)][string]$TenantFilter,
        [Parameter(Mandatory = $true)][string]$CustomerId,
        $Hits,
        $Settings
    )

    $Rules = Get-CIPPAccountMonitorRules
    $Window = [int]$Rules.window.hours * 3600
    $Now = [datetimeoffset]::UtcNow
    $NewKeys = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    $Users = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    $Earliest = [long]::MaxValue
    foreach ($Hit in $Hits) {
        $null = $NewKeys.Add([string]$Hit.RowKey)
        $null = $Users.Add([string]$Hit.UserPrincipalName)
        if ([long]$Hit.EventTime -lt $Earliest) { $Earliest = [long]$Hit.EventTime }
    }
    if ($NewKeys.Count -eq 0) { return }

    $HitTable = Get-CIPPTable -TableName 'AccountMonitorHits'
    $DetectionTable = Get-CIPPTable -TableName 'AccountMonitorDetections'
    $Levels = @{}
    foreach ($Level in $Rules.levels.PSObject.Properties) { $Levels[$Level.Name] = [int]$Level.Value }
    $CaseScore = if ($Settings.CaseLevel) { $Levels[[string]$Settings.CaseLevel] }
    $RemediateScore = if ($Settings.RemediateLevel) { $Levels[[string]$Settings.RemediateLevel] }
    $Protected = $null
    $Disabled = @(if ($Settings.DisabledRules) { $Settings.DisabledRules | ConvertFrom-Json })
    $Destinations = @(if ($Settings.AlertDestinations) { $Settings.AlertDestinations | ConvertFrom-Json })
    # written once at the end, the alerts after the detections they report are saved
    $Saved = [System.Collections.Generic.List[object]]::new()
    $ToAlert = [System.Collections.Generic.List[object]]::new()

    # a detection a new hit joins started at most one window before it, and holds hits from one window before that
    $ByUser = @{}
    foreach ($Row in Get-CIPPAzDataTableEntity @HitTable -Filter ("PartitionKey eq '$CustomerId' and RowKey ge '{0:D10}'" -f ($Earliest - 2 * $Window))) {
        $Upn = [string]$Row.UserPrincipalName
        if (-not $Users.Contains($Upn)) { continue }
        if (-not $ByUser[$Upn]) { $ByUser[$Upn] = [System.Collections.Generic.List[object]]::new() }
        $ByUser[$Upn].Add($Row)
    }

    foreach ($Upn in $ByUser.PSBase.Keys) {
        # a detection starts at a weighted hit, and one a new hit could join started within the hits read here: an account
        # with only unweighted hits (mailbox changes, sign-in methods) has none to look up
        $Weighted = $false
        foreach ($Hit in $ByUser[$Upn]) { if ([int]$Hit.Weight -gt 0) { $Weighted = $true; break } }
        if (-not $Weighted) { continue }
        $Key = $Upn -replace '[/\\#?\x00-\x1f]', '_'
        $Filter = "PartitionKey eq '$CustomerId' and RowKey ge '$($Key -replace "'", "''")|' and RowKey lt '$($Key -replace "'", "''")|~'"
        $Detections = [System.Collections.Generic.List[object]]::new()
        foreach ($Row in Get-CIPPAzDataTableEntity @DetectionTable -Filter $Filter) {
            $Detections.Add(@{ Start = [long]$Row.Start; Row = $Row; Hits = [System.Collections.Generic.List[object]]::new(); Touched = $false })
        }

        $ByUser[$Upn].Sort([System.Comparison[object]] { param($A, $B) ([long]$A.EventTime).CompareTo([long]$B.EventTime) })
        foreach ($Hit in $ByUser[$Upn]) {
            $Detection = $null
            foreach ($Candidate in $Detections) { if ([math]::Abs([long]$Hit.EventTime - $Candidate.Start) -lt $Window) { $Detection = $Candidate; break } }
            if (-not $Detection) {
                if ([int]$Hit.Weight -le 0) { continue }
                $Detection = @{ Start = [long]$Hit.EventTime; Row = $null; Hits = [System.Collections.Generic.List[object]]::new(); Touched = $false }
                $Detections.Add($Detection)
            }
            $Detection.Hits.Add($Hit)
            if ($NewKeys.Contains([string]$Hit.RowKey)) { $Detection.Touched = $true }
        }

        foreach ($Detection in $Detections) {
            if (-not $Detection.Touched) { continue }

            $ByRule = @{}
            $UserId = [string]$Detection.Row.UserId
            $LastHit = 0
            foreach ($Hit in $Detection.Hits) {
                $Rule = [string]$Hit.Rule
                if (-not $ByRule[$Rule]) { $ByRule[$Rule] = @{ Rule = $Rule; Weight = [int]$Hit.Weight; Count = 0; Learning = $true } }
                $ByRule[$Rule].Count++
                if ($Hit.Learning -ne $true) { $ByRule[$Rule].Learning = $false }
                if (-not $UserId -and $Hit.UserId) { $UserId = [string]$Hit.UserId }
                if ([long]$Hit.EventTime -gt $LastHit) { $LastHit = [long]$Hit.EventTime }
            }
            foreach ($Pair in @(@('MfaRegistered', 'MfaAfterFlaggedSignIn'), @('MailboxChange', 'MailboxChangeAfterFlaggedSignIn'))) {
                if (-not $ByRule[$Pair[0]] -or $Pair[1] -in $Disabled) { continue }
                foreach ($Change in $Detection.Hits) {
                    if ($Change.Rule -ne $Pair[0]) { continue }
                    foreach ($SignIn in $Detection.Hits) {
                        $After = [long]$Change.EventTime - [long]$SignIn.EventTime
                        if ($SignIn.Rule -notin $Rules.signInRules -or $After -lt 0 -or $After -gt $Window) { continue }
                        if (-not $ByRule[$Pair[1]]) { $ByRule[$Pair[1]] = @{ Rule = $Pair[1]; Weight = [int]$Rules.weights.($Pair[1]); Count = 0; Learning = $true } }
                        $ByRule[$Pair[1]].Count++
                        if ($SignIn.Learning -ne $true) { $ByRule[$Pair[1]].Learning = $false }
                        break
                    }
                }
            }

            $Score = 0
            $Kinds = 0
            $Strong = $false
            foreach ($Entry in $ByRule.PSBase.Values) {
                if ($Entry.Learning -or $Entry.Weight -le 0) { continue }
                $Score += $Entry.Weight
                $Kinds++
                if ($Entry.Rule -in $Rules.strongRules) { $Strong = $true }
            }
            # one weak finding with nothing beside it flags no account
            if (-not $Strong -and $Kinds -lt 2) { $Score = 0 }
            $LevelName = ''
            $LevelScore = 0
            foreach ($Name in $Levels.PSBase.Keys) { if ($Score -ge $Levels[$Name] -and $Levels[$Name] -gt $LevelScore) { $LevelName = $Name; $LevelScore = $Levels[$Name] } }
            if (-not $LevelName -and -not $Detection.Row) { continue }

            $Entity = @{
                PartitionKey      = $CustomerId
                RowKey            = '{0}|{1:D10}' -f $Key, $Detection.Start
                UserPrincipalName = $Upn
                UserId            = $UserId
                Start             = $Detection.Start
                LastHit           = $LastHit
                Score             = $Score
                Level             = $LevelName
                Rules             = [string](ConvertTo-Json -InputObject @($ByRule.PSBase.Values) -Compress -Depth 3)
                CaseId            = [string]$Detection.Row.CaseId
                Remediation       = [string]$Detection.Row.Remediation
                RemediatedAt      = [string]$Detection.Row.RemediatedAt
                AlertedAt         = [string]$Detection.Row.AlertedAt
            }

            $StartCase = -not $Entity.CaseId -and (($CaseScore -and $Score -ge $CaseScore) -or ($RemediateScore -and $Score -ge $RemediateScore))
            $Remediate = -not $Entity.RemediatedAt -and $RemediateScore -and $Score -ge $RemediateScore
            # a detection from directory or Exchange events alone only knows the name; a BEC case needs the id
            if (-not $Entity.UserId) {
                try {
                    $Entity.UserId = [string](New-GraphGetRequest -uri "https://graph.microsoft.com/v1.0/users/$([uri]::EscapeDataString($Upn))?`$select=id" -tenantid $TenantFilter -AsApp $true).id
                } catch {
                    if ($StartCase -or $Remediate) {
                        Write-LogMessage -API 'AccountMonitor' -tenant $TenantFilter -message "Account Monitoring flagged $Upn at level $LevelName but could not look the account up, so no BEC case was started. $($_.Exception.Message)" -sev Warning -LogData (Get-CippException -Exception $_)
                    }
                }
            }

            if ($StartCase -and $Entity.UserId -and $PSCmdlet.ShouldProcess($Upn, 'Start a BEC case')) {
                try {
                    $Prepared = New-CIPPBecRunRequest -TenantFilter $TenantFilter -UserId $Entity.UserId -UserPrincipalName $Upn -RequestedBy 'Account Monitoring'
                    # not at the priority of the collection task that starts it, or a burst of cases holds collection back
                    $Prepared.InputObject | Add-Member -NotePropertyName Priority -NotePropertyValue 3 -Force
                    $null = Start-CIPPOrchestrator -InputObject $Prepared.InputObject
                    $Entity.CaseId = [string]$Prepared.CaseId
                    Write-LogMessage -API 'AccountMonitor' -tenant $TenantFilter -message "Account Monitoring flagged $Upn at level $LevelName and started a BEC investigation [case $($Prepared.CaseId)]" -sev Info
                } catch {
                    Write-LogMessage -API 'AccountMonitor' -tenant $TenantFilter -message "Account Monitoring flagged $Upn at level $LevelName but could not start a BEC investigation. $($_.Exception.Message)" -sev Error -LogData (Get-CippException -Exception $_)
                }
            }

            if ($Remediate -and $Entity.UserId -and $PSCmdlet.ShouldProcess($Upn, 'Run BEC containment')) {
                if ($null -eq $Protected) {
                    $Protected = [System.Collections.Generic.List[string]]::new()
                    $ExclusionTable = Get-CIPPTable -TableName 'AuditLogUserExclusions'
                    foreach ($PartitionKey in (Get-CIPPTenantPartitionKey -TenantFilter $CustomerId).All) {
                        foreach ($Row in Get-CIPPAzDataTableEntity @ExclusionTable -Filter "PartitionKey eq '$($PartitionKey -replace "'", "''")'" -Property PartitionKey, RowKey) { $Protected.Add([string]$Row.RowKey) }
                    }
                    if ($Settings.ProtectedAccounts) { foreach ($Account in @($Settings.ProtectedAccounts | ConvertFrom-Json)) { $Protected.Add([string]($Account.value ?? $Account)) } }
                }
                $Entity.RemediatedAt = $Now.ToString('o')
                $IsProtected = $false
                foreach ($Pattern in $Protected) { if ($Upn -like $Pattern -or $Entity.UserId -like $Pattern) { $IsProtected = $true; break } }
                if ($IsProtected) {
                    $Entity.Remediation = '[{"Action":"None","state":"skipped","resultText":"This account is excluded from automatic remediation."}]'
                    Write-LogMessage -API 'AccountMonitor' -tenant $TenantFilter -message "Account Monitoring flagged $Upn at level $LevelName. Automatic remediation was skipped because the account is excluded." -sev Info
                } else {
                    try {
                        $Actions = @(Invoke-CIPPBecContainment -TenantFilter $TenantFilter -UserId $Entity.UserId -UserPrincipalName $Upn -CaseId $Entity.CaseId -Confirmed -Redacted -Headers 'Account Monitoring' -APIName 'AccountMonitor')
                        $Entity.Remediation = [string](ConvertTo-Json -InputObject @(foreach ($Action in $Actions) { @{ Action = $Action.Action; Target = $Action.Target; state = $Action.state; resultText = $Action.resultText } }) -Compress -Depth 3)
                        Write-LogMessage -API 'AccountMonitor' -tenant $TenantFilter -message "Account Monitoring flagged $Upn at level $LevelName and ran automatic remediation: $(@($Actions.Action) -join ', ')" -sev Info
                    } catch {
                        $Entity.Remediation = [string](ConvertTo-Json -InputObject @(@{ Action = 'None'; state = 'failed'; resultText = [string]$_.Exception.Message }) -Compress)
                        Write-LogMessage -API 'AccountMonitor' -tenant $TenantFilter -message "Account Monitoring flagged $Upn at level $LevelName but automatic remediation failed. Contain the account by hand from its BEC case. $($_.Exception.Message)" -sev Error -LogData (Get-CippException -Exception $_)
                    }
                }
            }

            # without the setting, an alert waits until the account reaches the level that starts a case or remediation
            $Alert = -not $Entity.AlertedAt -and $LevelName -and ($Settings.AlertOnAnyFlag -eq $true -or ($CaseScore -and $Score -ge $CaseScore) -or ($RemediateScore -and $Score -ge $RemediateScore))
            if ($Alert) { $Entity.AlertedAt = $Now.ToString('o') }
            $Saved.Add($Entity)
            if ($Alert -and $Destinations.Count -gt 0) { $ToAlert.Add($Entity) }
        }
    }

    if ($Saved.Count -gt 0) { $null = Add-CIPPAzDataTableEntity @DetectionTable -Entity @($Saved) -Force }
    foreach ($Entity in $ToAlert) { Send-CIPPAccountMonitorAlert -TenantFilter $TenantFilter -Detection $Entity -Destinations $Destinations -Labels $Rules.labels }
    # hits older than 30 days are removed by Start-TableCleanup, not by every run
}
