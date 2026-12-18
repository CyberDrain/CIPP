Function Invoke-ListSensitivityLabelPolicyTemplates {
    <#
    .FUNCTIONALITY
        Entrypoint,AnyTenant
    .ROLE
        Security.SensitivityLabel.Read
    .DESCRIPTION
        Lists saved sensitivity label policy templates: the policy name, its labels by name, the scope when it is all users, and its settings.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)
    # Return only the template with this GUID
    $ID = $Request.Query.ID

    try {
        $Table = Get-CippTable -tablename 'templates'
        $Rows = Get-CIPPAzDataTableEntity @Table -ErrorAction Stop -Filter "PartitionKey eq 'SensitivityLabelPolicyTemplate'" -Property PartitionKey, RowKey, JSON
        $Templates = foreach ($Row in $Rows) {
            if ($ID -and $Row.RowKey -ne $ID) { continue }
            $Template = $Row.JSON | ConvertFrom-Json
            $Template.PSObject.Properties.Add([psnoteproperty]::new('GUID', $Row.RowKey))
            $Template
        }
        $Body = @($Templates | Sort-Object -Property Name)
        $StatusCode = [HttpStatusCode]::OK
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        $Body = @{ Results = "Could not read the label policy templates: $($ErrorMessage.NormalizedError)" }
        $StatusCode = Get-CippErrorStatusCode -ErrorRecord $_
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = $Body
        })
}
