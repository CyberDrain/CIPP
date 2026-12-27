function Start-AuditLogFeedV3 {
    <#
    .SYNOPSIS
        Timer entrypoint, every 2 minutes, for everything that reads the Office 365 Management Activity API: audit log alerts
        and Account Monitoring.
    .DESCRIPTION
        Each tick works out which tenants and content types are in scope (Get-CIPPAuditLogTenantScope: the tenants the
        alert rules cover and the tenants Account Monitoring covers) and lists every one of them through
        Start-CIPPAuditLogFeedListRun, whose post-execution fans the new blobs out to batch tasks that run the alert rules
        and Account Monitoring over them. While a cycle is still going (the AuditLogFeedListV3 run, or an AuditLogFeedBlobsV3
        run of its family) the tick leaves it be; the cursors carry on from where it stops. Once a day it raises an alert for
        each enabled rule without an anchor, which the engine skips. Searches users start are downloaded by
        Start-AuditLogIngestionV2, on its own timer.
    .FUNCTIONALITY
        Entrypoint
    #>
    [CmdletBinding(SupportsShouldProcess = $true)]
    param()

    try {
        $Scope = @(Get-CIPPAuditLogTenantScope)
        $Bridge = 'Craft.Services.OrchestratorBridge' -as [type]
        if ($Bridge -and ([Craft.Services.OrchestratorBridge]::IsRunActive('AuditLogFeedListV3') -or [Craft.Services.OrchestratorBridge]::IsRunActive('AuditLogFeedBlobsV3'))) {
            Write-Information 'AuditLogFeedV3: a feed cycle is still going'
        } else {
            if ($PSCmdlet.ShouldProcess('Start-AuditLogFeedV3', 'Poll the audit log feed')) {
                $Queued = Start-CIPPAuditLogFeedListRun -Tenants $Scope
                Write-Information "AuditLogFeedV3: $Queued listing task(s) queued"
            }

        }

        # A tenant Account Monitoring starts covering has its sign-in history read once, before its sign-ins are judged;
        # tried again an hour after a failure, or 12 hours after a run that never finished.
        $FeedTable = Get-CIPPTable -TableName 'AccountMonitorFeed'
        $Learning = @{}
        foreach ($Row in @(Get-CIPPAzDataTableEntity @FeedTable -Filter "RowKey eq 'Learning'")) { $Learning[[string]$Row.PartitionKey] = $Row }
        # Twenty-five a minute whatever the feed's cadence (at most 75 a tick), and never more than a hundred learning at once: all of a large instance's
        # tenants at once take every worker slot for minutes and hold the feed back.
        $LastLearnStart = [datetime]::MinValue
        $InFlight = 0
        $StaleAfter = [datetime]::UtcNow.AddHours(-12)
        foreach ($Row in $Learning.Values) {
            if (-not $Row.StartedAt) { continue }
            $RowStarted = ([datetimeoffset]$Row.StartedAt).UtcDateTime
            if ($RowStarted -gt $LastLearnStart) { $LastLearnStart = $RowStarted }
            if ($Row.Status -eq 'Learning' -and $RowStarted -ge $StaleAfter) { $InFlight++ }
        }
        $LearnMinutes = if ($LastLearnStart -eq [datetime]::MinValue) { 1.0 } else { [Math]::Min(3.0, [Math]::Max(1.0, ([datetime]::UtcNow - $LastLearnStart).TotalMinutes)) }
        $LearnBudget = [Math]::Min([Math]::Floor(25 * $LearnMinutes), 100.0 - $InFlight)
        $LearnStarted = 0
        foreach ($Tenant in $Scope.Where({ $_.Monitor })) {
            $State = $Learning[[string]$Tenant.customerId]
            if ($State.Status -eq 'Learned') { continue }
            $RetryAfter = [datetime]::UtcNow.AddHours($(if ($State.Status -eq 'Failed') { -1 } else { -12 }))
            if ($State.StartedAt -and ([datetimeoffset]$State.StartedAt).UtcDateTime -ge $RetryAfter) { continue }
            if ($LearnStarted -ge $LearnBudget) { break }
            $LearnStarted++
            $null = Add-CIPPAzDataTableEntity @FeedTable -Entity @{ PartitionKey = [string]$Tenant.customerId; RowKey = 'Learning'; Status = 'Learning'; StartedAt = [datetime]::UtcNow.ToString('o') } -Force
            $null = Start-CIPPOrchestrator -InputObject ([pscustomobject]@{
                    OrchestratorName = "AccountMonitorLearn_$($Tenant.customerId)"
                    Batch            = @([pscustomobject]@{ FunctionName = 'AccountMonitorLearn'; customerId = [string]$Tenant.customerId; TenantFilter = $Tenant.defaultDomainName })
                    SkipLog          = $true
                    Priority         = 3
                })
        }
    } catch {
        Write-LogMessage -API 'AuditLogFeedV3' -message 'Audit log feed stage failed' -sev Error -LogData (Get-CippException -Exception $_)
    }

    # Once a day, an alert for each enabled rule the engine skips for want of an anchor (Get-CIPPAuditLogRuleAnchor).
    try {
        $ConfigTable = Get-CIPPTable -TableName 'Config'
        $Today = [datetime]::UtcNow.ToString('yyyy-MM-dd')
        $Checked = Get-CIPPAzDataTableEntity @ConfigTable -Filter "PartitionKey eq 'AuditLogRuleAnchorCheck' and RowKey eq 'AuditLogRuleAnchorCheck'"
        if ($Checked.Date -ne $Today) {
            $RuleTable = Get-CIPPTable -TableName 'WebhookRules'
            foreach ($Rule in (Get-CIPPAzDataTableEntity @RuleTable)) {
                if ($Rule.Disabled -eq $true -or [string]::IsNullOrEmpty($Rule.Tenants)) { continue }
                $Conditions = $Rule.Conditions | ConvertFrom-Json -ErrorAction SilentlyContinue
                $Groups = @(Split-CIPPAuditLogConditions -Conditions $Conditions)
                if ($Groups.Count -gt 0 -and $Groups.Where({ $null -eq (Get-CIPPAuditLogRuleAnchor -Conditions $_.Conditions) }, 'First').Count -eq 0) { continue }
                $Name = if ($Rule.AlertComment) { "'$($Rule.AlertComment)'" } else { $Rule.RowKey }
                Write-LogMessage -API 'AuditLogFeedV3' -message "Audit log alert $Name is skipped: each group of its conditions needs an Operation, UserId or UserKey condition using Equals, In, or Like with at least three characters of text. Edit the alert to add one." -sev Alert
            }
            Add-CIPPAzDataTableEntity @ConfigTable -Entity @{ PartitionKey = 'AuditLogRuleAnchorCheck'; RowKey = 'AuditLogRuleAnchorCheck'; Date = $Today } -Force
        }
    } catch {
        Write-Information "AuditLogFeedV3: could not check the audit log rules for anchors: $($_.Exception.Message)"
    }
}
