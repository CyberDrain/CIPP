function Invoke-EditDefenderIndicatorTemplate {
    <#
    .FUNCTIONALITY
        Entrypoint,AnyTenant
    .ROLE
        Security.Defender.ReadWrite
    .SYNOPSIS
        Change a Defender indicator template
    .DESCRIPTION
        Replaces the action, values, title, note and severity of a saved Defender indicator template. The indicator type cannot be changed. An empty list of values takes back the entries the template created on each tenant at the next baseline run that remediates.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $APIName = $Request.Params.CIPPEndpoint
    $Headers = $Request.Headers

    if (-not (Test-CippTemplateWriteAccess)) {
        Write-LogMessage -headers $Headers -API $APIName -tenant 'Global' -message 'Refused to change a Defender indicator template: the role is limited to specific tenants.' -Sev Warning
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::Forbidden; Body = @{ Results = 'Roles limited to specific tenants cannot change or remove shared templates.' } })
    }

    # The template to change.
    $ID = $Request.Body.GUID
    # Name of the template.
    $TemplateName = $Request.Body.templateName
    # Must match the type the template was created with.
    $IndicatorType = $Request.Body.IndicatorType
    # The values, one per entry: up to 500 values and 100,000 characters in total. An empty list takes the entries back.
    $Values = $Request.Body.Values
    # Allowed, Audit, Warn, Block or BlockAndRemediate. Certificates take Allowed or BlockAndRemediate; IP addresses, URLs and domains take Allowed, Audit, Warn or Block.
    $Action = $Request.Body.Action
    # Shown as the indicator's title in Defender.
    $Title = $Request.Body.Title
    # Optional note, added to the description in Defender after CIPP's template mark.
    $Description = $Request.Body.Description
    # Optional alert severity: Informational, Low, Medium or High.
    $Severity = $Request.Body.Severity
    # Must be true when Action is Allowed: Defender will trust these values on every tenant the baseline reaches.
    $AcknowledgeAllow = $Request.Body.acknowledgeAllow

    try {
        if (-not $Request.Body.GUID) { throw [System.ArgumentException]::new('GUID is required to edit a template.') }
        if ($TemplateName -isnot [string] -or [string]::IsNullOrWhiteSpace($TemplateName)) {
            throw [System.ArgumentException]::new('templateName is required.')
        }
        $Table = Get-CippTable -tablename 'templates'
        try { $SafeID = ConvertTo-CIPPODataFilterValue -Value $ID -Type Guid } catch { throw [System.ArgumentException]::new("'$ID' is not a valid template ID.") }
        $Entity = Get-CIPPAzDataTableEntity @Table -Filter "PartitionKey eq 'DefenderIndicatorTemplate' and RowKey eq '$SafeID'"
        if (-not $Entity) { throw [System.Management.Automation.ItemNotFoundException]::new("Defender indicator template $ID not found.") }
        $Stored = [CIPP.CippJson]::ConvertFromJson($Entity.JSON, $null)
        if ($IndicatorType -cne $Stored.indicatorType) {
            throw [System.ArgumentException]::new("The indicator type of a template cannot be changed. '$($Stored.templateName)' holds $($Stored.indicatorType) values: create a new template for another type.")
        }
        if ($null -eq $Request.Body.Values) { throw [System.ArgumentException]::new("Values is required. Send an empty list to take the template's entries back.") }
        $Checked = Resolve-CIPPDefenderIndicatorInput -IndicatorType $IndicatorType -Action $Action -Values $Values -Title $Title -Description $Description -Severity $Severity -AcknowledgeAllow $AcknowledgeAllow -AllowNoValues
        if ($Checked.Error) { throw [System.ArgumentException]::new($Checked.Error) }

        $Template = [ordered]@{
            templateName  = $TemplateName.Trim()
            indicatorType = $IndicatorType
            action        = $Action
            values        = @($Checked.Values)
            title         = $Title.Trim()
            description   = "$Description".Trim()
            severity      = $Severity
        }
        $Table.Force = $true
        Add-CIPPAzDataTableEntity @Table -Entity @{
            JSON         = [CIPP.CippJson]::ToJson($Template, 5) ?? (ConvertTo-Json -InputObject $Template -Depth 5 -Compress)
            RowKey       = "$ID"
            PartitionKey = 'DefenderIndicatorTemplate'
        }
        $Result = "Updated Defender indicator template '$($Template.templateName)': $($Checked.Values.Count) $Action $IndicatorType values."
        Write-LogMessage -headers $Headers -API $APIName -tenant 'Global' -message "$Result GUID $ID" -Sev Info
        $StatusCode = [HttpStatusCode]::OK
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        $Result = "Failed to update the Defender indicator template: $($_.Exception.Message)"
        $StatusCode = Get-CippErrorStatusCode -ErrorRecord $_
        Write-LogMessage -headers $Headers -API $APIName -tenant 'Global' -message $Result -Sev $(if ([int]$StatusCode -lt 500) { 'Warning' } else { 'Error' }) -LogData $ErrorMessage
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = @{ Results = $Result }
        })
}
