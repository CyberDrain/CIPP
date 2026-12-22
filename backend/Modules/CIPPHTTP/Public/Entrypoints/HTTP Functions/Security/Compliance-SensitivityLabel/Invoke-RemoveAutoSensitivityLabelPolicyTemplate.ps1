Function Invoke-RemoveAutoSensitivityLabelPolicyTemplate {
    <#
    .FUNCTIONALITY
        Entrypoint,AnyTenant
    .ROLE
        Security.SensitivityLabel.ReadWrite
    .DESCRIPTION
        Deletes a saved auto-labeling policy template. The auto-labeling policies in tenants are not changed.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $APIName = $Request.Params.CIPPEndpoint
    $Headers = $Request.Headers

    if (-not (Test-CippTemplateWriteAccess)) {
        Write-LogMessage -headers $Headers -API $APIName -tenant 'Global' -message 'Refused to delete an auto-labeling policy template: the role is limited to specific tenants.' -Sev Warning
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::Forbidden; Body = @{ Results = 'Roles limited to specific tenants cannot change or remove shared templates.' } })
    }

    # The GUID of the template to delete
    $ID = $Request.Body.ID ?? $Request.Query.ID
    try {
        $SafeID = ConvertTo-CIPPODataFilterValue -Value $ID -Type Guid
    } catch {
        Write-LogMessage -headers $Headers -API $APIName -tenant 'Global' -message "Did not delete an auto-labeling policy template: '$ID' is not a valid template ID." -Sev Warning
        return ([HttpResponseContext]@{
                StatusCode = [HttpStatusCode]::BadRequest
                Body       = @{ Results = "'$ID' is not a valid template ID." }
            })
    }

    try {
        $Table = Get-CippTable -tablename 'templates'
        $Row = Get-CIPPAzDataTableEntity @Table -ErrorAction Stop -Filter "PartitionKey eq 'AutoSensitivityLabelPolicyTemplate' and RowKey eq '$SafeID'" -Property PartitionKey, RowKey
        if (-not $Row) {
            Write-LogMessage -headers $Headers -API $APIName -tenant 'Global' -message "Did not delete auto-labeling policy template $($ID): it does not exist." -Sev Warning
            return ([HttpResponseContext]@{
                    StatusCode = [HttpStatusCode]::NotFound
                    Body       = @{ Results = 'This template no longer exists. Refresh the list.' }
                })
        }
        Remove-CIPPAzDataTableEntity -Force @Table -Entity $Row
        $Result = "Deleted auto-labeling policy template $ID. Auto-labeling policies in tenants are not changed."
        Write-LogMessage -headers $Headers -API $APIName -tenant 'Global' -message $Result -Sev Info
        $StatusCode = [HttpStatusCode]::OK
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        $Result = "Failed to delete auto-labeling policy template $($ID): $($ErrorMessage.NormalizedError)"
        Write-LogMessage -headers $Headers -API $APIName -tenant 'Global' -message $Result -Sev Error -LogData $ErrorMessage
        $StatusCode = [HttpStatusCode]::InternalServerError
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = @{ Results = $Result }
        })
}
