function Invoke-ListAudienceTemplates {
    <#
    .FUNCTIONALITY
        Entrypoint,AnyTenant
    .ROLE
        Identity.Group.Read
    .DESCRIPTION
        Lists the saved audience templates, each with its name, description and rule, plus the community repository it came from (source) and whether it is synced from one (isSynced). Pass id to return a single template. An audience is a rule-defined set of users that baselines deploy to groups; this lists the definitions, not any tenant's members.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    # The GUID of one audience template to return
    $Id = $Request.Query.id
    if ($Id -and -not [guid]::TryParse($Id, [ref][guid]::Empty)) {
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = @{ Results = "'$Id' is not an audience id." } })
    }
    if ($Id) { $Id = ([guid]$Id).ToString() }
    try {
        $Templates = Get-CIPPAudienceTemplate -Id $Id
        if ($Id -and $Templates.PSBase.Count -eq 0) { throw [System.Management.Automation.ItemNotFoundException]::new("Audience $Id does not exist.") }
        # Where each audience came from: rows imported from or saved to a community repository carry its name and file SHA.
        $Table = Get-CippTable -tablename 'templates'
        $Filter = if ($Id) { "PartitionKey eq 'AudienceTemplate' and RowKey eq '$Id'" } else { "PartitionKey eq 'AudienceTemplate'" }
        $Sources = @{}
        foreach ($Row in Get-CIPPAzDataTableEntity @Table -Filter $Filter -Property 'PartitionKey', 'RowKey', 'Source', 'SHA') { $Sources[$Row.RowKey] = $Row }
        $Body = @(@(foreach ($Key in $Templates.PSBase.Keys) {
                    $Template = $Templates[$Key]
                    $Template.PSObject.Properties.Add([psnoteproperty]::new('source', $Sources[$Key].Source))
                    $Template.PSObject.Properties.Add([psnoteproperty]::new('isSynced', -not [string]::IsNullOrEmpty($Sources[$Key].SHA)))
                    $Template
                }) | Sort-Object -Property name)
        $StatusCode = [HttpStatusCode]::OK
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        $Body = @{ Results = "Could not list audience templates: $($ErrorMessage.NormalizedError)" }
        $StatusCode = Get-CippErrorStatusCode -ErrorRecord $_
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = $Body
        })
}
