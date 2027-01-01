function Start-AuditLogRuleAnchorCheck {
    <#
    .SYNOPSIS
        Daily timer: an alert for each enabled audit log rule the engine skips for want of an anchor (Get-CIPPAuditLogRuleAnchor).
    .FUNCTIONALITY
        Entrypoint
    #>
    [CmdletBinding(SupportsShouldProcess = $true)]
    param()

    if (-not $PSCmdlet.ShouldProcess('Audit log alerts', 'Report the alerts that have no anchor')) { return }
    try {
        $RuleTable = Get-CIPPTable -TableName 'WebhookRules'
        foreach ($Rule in (Get-CIPPAzDataTableEntity @RuleTable -Filter "PartitionKey eq 'Webhookv2'")) {
            if ($Rule.Disabled -eq $true -or [string]::IsNullOrEmpty($Rule.Tenants)) { continue }
            $Conditions = $Rule.Conditions | ConvertFrom-Json -ErrorAction SilentlyContinue
            $Groups = @(Split-CIPPAuditLogConditions -Conditions $Conditions)
            if ($Groups.Count -gt 0 -and $Groups.Where({ $null -eq (Get-CIPPAuditLogRuleAnchor -Conditions $_.Conditions) }, 'First').Count -eq 0) { continue }
            $Name = if ($Rule.AlertComment) { "'$($Rule.AlertComment)'" } else { $Rule.RowKey }
            Write-LogMessage -API 'AuditLogFeedV3' -message "Audit log alert $Name is skipped: each group of its conditions needs an Operation, UserId or UserKey condition using Equals, In, or Like with at least three characters of text. Edit the alert to add one." -sev Alert
        }
    } catch {
        Write-Information "AuditLogFeedV3: could not check the audit log rules for anchors: $($_.Exception.Message)"
    }
}
