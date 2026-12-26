function Invoke-RemoveDefenderIndicatorTemplate {
    <#
    .FUNCTIONALITY
        Entrypoint,AnyTenant
    .ROLE
        Security.Defender.ReadWrite
    .SYNOPSIS
        Delete a Defender indicator template
    .DESCRIPTION
        Deletes a saved Defender indicator template. Indicators it already created stay in the tenants: to take them back, save the template with no values, let the baseline run, then delete it.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $APIName = $Request.Params.CIPPEndpoint
    $Headers = $Request.Headers

    if (-not (Test-CippTemplateWriteAccess)) {
        Write-LogMessage -headers $Headers -API $APIName -tenant 'Global' -message 'Refused to delete a Defender indicator template: the role is limited to specific tenants.' -Sev Warning
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::Forbidden; Body = @{ Results = 'Roles limited to specific tenants cannot change or remove shared templates.' } })
    }

    # The template to delete.
    $ID = $Request.Query.ID ?? $Request.Body.ID

    try {
        $Table = Get-CippTable -tablename 'templates'
        try { $SafeID = ConvertTo-CIPPODataFilterValue -Value $ID -Type Guid } catch { throw [System.ArgumentException]::new("'$ID' is not a valid template ID.") }
        $Entity = Get-CIPPAzDataTableEntity @Table -Filter "PartitionKey eq 'DefenderIndicatorTemplate' and RowKey eq '$SafeID'"
        if (-not $Entity) { throw [System.Management.Automation.ItemNotFoundException]::new("Defender indicator template $ID not found.") }
        Remove-CIPPAzDataTableEntity -Force @Table -Entity $Entity
        $Result = "Deleted Defender indicator template '$([CIPP.CippJson]::ConvertFromJson($Entity.JSON, $null).templateName)'. Indicators it already created stay in the tenants."
        Write-LogMessage -headers $Headers -API $APIName -tenant 'Global' -message "$Result GUID $ID" -Sev Info
        $StatusCode = [HttpStatusCode]::OK
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        $Result = "Failed to delete the Defender indicator template: $($_.Exception.Message)"
        $StatusCode = Get-CippErrorStatusCode -ErrorRecord $_
        Write-LogMessage -headers $Headers -API $APIName -tenant 'Global' -message $Result -Sev $(if ([int]$StatusCode -lt 500) { 'Warning' } else { 'Error' }) -LogData $ErrorMessage
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = @{ Results = $Result }
        })
}
