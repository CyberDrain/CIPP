function Invoke-AddDefenderDetectionRuleTemplate {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        Security.Defender.ReadWrite
    .SYNOPSIS
        Save a Defender custom detection template
    .DESCRIPTION
        Saves a Microsoft Defender XDR custom detection rule as a template, either from the fields given or from a rule of one tenant (tenantFilter and ruleId). The Defender Custom Detection Template baseline keeps that rule on the tenants it is assigned to. A template raises alerts only: saving from a tenant leaves out the rule's automatic actions and device scope and says so. Saving a template writes nothing to any tenant.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $APIName = $Request.Params.CIPPEndpoint
    $Headers = $Request.Headers
    # The tenant to save a rule from. Only with ruleId.
    $TenantFilter = $Request.Body.tenantFilter
    # Save this rule of the tenant as a template: the id as listed by ListDefenderDetectionRules. Leave out to send the fields instead.
    $RuleId = $Request.Body.ruleId
    $LogTenant = if ($RuleId) { "$TenantFilter" } else { 'Global' }

    $Refusal = if (-not $RuleId) {
        $null
    } elseif ($TenantFilter -isnot [string] -or [string]::IsNullOrWhiteSpace($TenantFilter) -or $TenantFilter -eq 'AllTenants') {
        'tenantFilter must name one tenant.'
    } elseif ($RuleId -isnot [string] -or $RuleId -notmatch '\A([0-9]{1,100}|[A-Za-z][A-Za-z0-9_-]{0,99})\z') {
        'ruleId must be the id of a custom detection rule.'
    }
    if ($Refusal) {
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = @{ Results = $Refusal } })
    }

    try {
        $Notes = [System.Collections.Generic.List[string]]::new()
        if ($RuleId) {
            $Found = @(Get-CIPPDefenderDetectionRule -TenantFilter $TenantFilter).Where({ $_.id -eq $RuleId }, 'First')
            if (-not $Found) { throw [System.Management.Automation.ItemNotFoundException]::new("That custom detection no longer exists in $TenantFilter. Refresh the list and try again.") }
            $Rule = $Found[0]
            $Source = [pscustomobject]@{
                displayName        = $Rule.displayName
                alertTitle         = $Rule.alertTitle
                alertDescription   = $Rule.alertDescription
                severity           = $Rule.severity
                frequency          = $Rule.frequency
                queryText          = $Rule.queryText
                recommendedActions = $Rule.recommendedActions
                tactics            = $Rule.tactics
                entityMappings     = [pscustomobject]$Rule.entityMappings
                customDetails      = $Rule.customDetails
            }
            if ($Rule.automatedActionNames) {
                $Words = foreach ($Action in $Rule.automatedActionNames) { ($Action -creplace '(?<=[a-z])(?=[A-Z])', ' ').ToLowerInvariant() }
                $Notes.Add("Left out the rule's automatic actions ($($Words -join ', ')): a template raises alerts only.")
            }
            if ($Rule.deviceGroups) { $Notes.Add("Left out the rule's device scope ($($Rule.deviceGroups -join ', ')): the template's rule covers all devices.") }
            $Notes.Add("The rule stays in $TenantFilter as it is, so assigning this template to $TenantFilter reports a conflict until you remove that rule on the Custom Detections page.")
        } else {
            $Source = [pscustomobject]@{
                # Name of the rule in Defender. The template is listed under it.
                displayName        = $Request.Body.displayName
                # Title of the alerts the rule raises. May hold up to three {{column}} placeholders, shared with the alert description.
                alertTitle         = $Request.Body.alertTitle
                # Text of the alerts the rule raises.
                alertDescription   = $Request.Body.alertDescription
                # informational, low, medium or high.
                severity           = $Request.Body.severity
                # PT0S (near real time), PT1H, PT3H, PT12H or P1D.
                frequency          = $Request.Body.frequency
                # The advanced hunting query in KQL, sent exactly as written; CIPP variables are not filled in. It must return Timestamp and ReportId, and name them when it picks its columns.
                queryText          = $Request.Body.queryText
                # Optional advice shown on the alert.
                recommendedActions = $Request.Body.recommendedActions
                # MITRE ATT&CK tactics, each with tactic and techniques (technique and subTechniques), in Microsoft's spelling.
                tactics            = $Request.Body.tactics
                # Entity mappings by type, for example accounts with aadUserIdColumn. A query that picks its columns must name at least one of them.
                entityMappings     = $Request.Body.entityMappings
                # Optional extra details on the alert: a name for each query column.
                customDetails      = $Request.Body.customDetails
                # Refused: a template raises alerts only.
                automatedActions   = $Request.Body.automatedActions
                # Refused: a template covers all devices.
                organizationalScope = $Request.Body.organizationalScope
            }
        }

        $Table = Get-CippTable -tablename 'templates'
        $Others = foreach ($Row in (Get-CIPPAzDataTableEntity @Table -Filter "PartitionKey eq 'DefenderDetectionRuleTemplate'")) {
            try { [CIPP.CippJson]::ConvertFromJson($Row.JSON, $null) } catch { continue }
        }
        $Template = Resolve-CIPPDefenderDetectionRuleTemplate -Template $Source -Others $Others

        $GUID = (New-Guid).GUID
        Add-CIPPAzDataTableEntity @Table -Entity @{
            JSON         = [CIPP.CippJson]::ToJson($Template, 20) ?? (ConvertTo-Json -InputObject $Template -Depth 20 -Compress)
            RowKey       = "$GUID"
            PartitionKey = 'DefenderDetectionRuleTemplate'
        }
        $Notes.Insert(0, "Saved custom detection template '$($Template.displayName)'.")
        $Result = $Notes -join ' '
        Write-LogMessage -headers $Headers -API $APIName -tenant $LogTenant -message "$Result GUID $GUID" -Sev Info
        $StatusCode = [HttpStatusCode]::OK
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        $StatusCode = Get-CippErrorStatusCode -ErrorRecord $_
        $Result = if ([int]$StatusCode -lt 500) { $_.Exception.Message } else { "Failed to save the custom detection template: $($ErrorMessage.NormalizedError)" }
        Write-LogMessage -headers $Headers -API $APIName -tenant $LogTenant -message $Result -Sev $(if ([int]$StatusCode -lt 500) { 'Warning' } else { 'Error' }) -LogData $ErrorMessage
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = @{ Results = $Result }
        })
}
