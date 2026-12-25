function Invoke-RemoveDefenderDetectionRuleTemplate {
    <#
    .FUNCTIONALITY
        Entrypoint,AnyTenant
    .ROLE
        Security.Defender.ReadWrite
    .SYNOPSIS
        Delete a Defender custom detection template
    .DESCRIPTION
        Deletes a saved Defender custom detection template. Rules it already created stay in the tenants: remove them on the Custom Detections page.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $APIName = $Request.Params.CIPPEndpoint
    $Headers = $Request.Headers

    if (-not (Test-CippTemplateWriteAccess)) {
        Write-LogMessage -headers $Headers -API $APIName -tenant 'Global' -message 'Refused to delete a custom detection template: the role is limited to specific tenants.' -Sev Warning
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::Forbidden; Body = @{ Results = 'Roles limited to specific tenants cannot change or remove shared templates.' } })
    }

    # The template to delete.
    $ID = $Request.Query.ID ?? $Request.Body.ID

    try {
        $Table = Get-CippTable -tablename 'templates'
        try { $SafeID = ConvertTo-CIPPODataFilterValue -Value $ID -Type Guid } catch { throw [System.ArgumentException]::new("'$ID' is not a valid template ID.") }
        $Entity = Get-CIPPAzDataTableEntity @Table -Filter "PartitionKey eq 'DefenderDetectionRuleTemplate' and RowKey eq '$SafeID'"
        if (-not $Entity) { throw [System.Management.Automation.ItemNotFoundException]::new("Custom detection template $ID not found.") }
        Remove-CIPPAzDataTableEntity -Force @Table -Entity $Entity
        $Result = "Deleted custom detection template '$([CIPP.CippJson]::ConvertFromJson($Entity.JSON, $null).displayName)'. Rules it already created stay in the tenants: remove them on the Custom Detections page."
        Write-LogMessage -headers $Headers -API $APIName -tenant 'Global' -message "$Result GUID $ID" -Sev Info
        $StatusCode = [HttpStatusCode]::OK
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        $StatusCode = Get-CippErrorStatusCode -ErrorRecord $_
        $Result = "Failed to delete the custom detection template: $($_.Exception.Message)"
        Write-LogMessage -headers $Headers -API $APIName -tenant 'Global' -message $Result -Sev $(if ([int]$StatusCode -lt 500) { 'Warning' } else { 'Error' }) -LogData $ErrorMessage
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = @{ Results = $Result }
        })
}
