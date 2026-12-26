function Invoke-EditDefenderDetectionRuleTemplate {
    <#
    .FUNCTIONALITY
        Entrypoint,AnyTenant
    .ROLE
        Security.Defender.ReadWrite
    .SYNOPSIS
        Change a Defender custom detection template
    .DESCRIPTION
        Replaces the fields of a saved Defender custom detection template. Tenants that hold it are updated on the next baseline run that remediates: the rule is changed in place, not created again.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $APIName = $Request.Params.CIPPEndpoint
    $Headers = $Request.Headers

    if (-not (Test-CippTemplateWriteAccess)) {
        Write-LogMessage -headers $Headers -API $APIName -tenant 'Global' -message 'Refused to change a custom detection template: the role is limited to specific tenants.' -Sev Warning
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::Forbidden; Body = @{ Results = 'Roles limited to specific tenants cannot change or remove shared templates.' } })
    }

    # The template to change.
    $ID = $Request.Body.GUID
    if (-not $Request.Body.GUID) {
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = @{ Results = 'GUID is required to edit a template.' } })
    }

    try {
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
        $Table = Get-CippTable -tablename 'templates'
        try { $SafeID = ConvertTo-CIPPODataFilterValue -Value $ID -Type Guid } catch { throw [System.ArgumentException]::new("'$ID' is not a valid template ID.") }
        $Entity = Get-CIPPAzDataTableEntity @Table -Filter "PartitionKey eq 'DefenderDetectionRuleTemplate' and RowKey eq '$SafeID'"
        if (-not $Entity) { throw [System.Management.Automation.ItemNotFoundException]::new("Custom detection template $ID not found.") }
        $Others = foreach ($Row in (Get-CIPPAzDataTableEntity @Table -Filter "PartitionKey eq 'DefenderDetectionRuleTemplate'")) {
            if ($Row.RowKey -eq $Entity.RowKey) { continue }
            try { [CIPP.CippJson]::ConvertFromJson($Row.JSON, $null) } catch { continue }
        }
        $Template = Resolve-CIPPDefenderDetectionRuleTemplate -Template $Source -Others $Others

        $Table.Force = $true
        Add-CIPPAzDataTableEntity @Table -Entity @{
            JSON         = [CIPP.CippJson]::ToJson($Template, 20) ?? (ConvertTo-Json -InputObject $Template -Depth 20 -Compress)
            RowKey       = "$($Entity.RowKey)"
            PartitionKey = 'DefenderDetectionRuleTemplate'
        }
        $Result = "Updated custom detection template '$($Template.displayName)'."
        Write-LogMessage -headers $Headers -API $APIName -tenant 'Global' -message "$Result GUID $ID" -Sev Info
        $StatusCode = [HttpStatusCode]::OK
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        $StatusCode = Get-CippErrorStatusCode -ErrorRecord $_
        $Result = if ([int]$StatusCode -lt 500) { $_.Exception.Message } else { "Failed to update the custom detection template: $($ErrorMessage.NormalizedError)" }
        Write-LogMessage -headers $Headers -API $APIName -tenant 'Global' -message $Result -Sev $(if ([int]$StatusCode -lt 500) { 'Warning' } else { 'Error' }) -LogData $ErrorMessage
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = @{ Results = $Result }
        })
}
