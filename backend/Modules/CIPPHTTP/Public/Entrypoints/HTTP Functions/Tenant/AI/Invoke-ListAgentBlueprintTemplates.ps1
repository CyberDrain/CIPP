function Invoke-ListAgentBlueprintTemplates {
    <#
    .FUNCTIONALITY
        Entrypoint,AnyTenant
    .ROLE
        Tenant.ApplicationTemplates.Read
    .DESCRIPTION
        Lists the saved agent blueprint templates that baselines can deploy to tenants.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $Table = Get-CippTable -tablename 'templates'
    $Templates = foreach ($Row in Get-CIPPAzDataTableEntity @Table -Filter "PartitionKey eq 'AgentBlueprintTemplate'") {
        $Template = try { [CIPP.CippJson]::ConvertFromJson($Row.JSON, $null) } catch { continue }
        $Template.PSObject.Properties.Add([psnoteproperty]::new('GUID', $Row.RowKey))
        $Names = @(foreach ($Api in $Template.permissions.PSObject.Properties) {
                foreach ($Permission in $Api.Value.applicationPermissions) { "$($Permission.value) (Application)" }
                foreach ($Permission in $Api.Value.delegatedPermissions) { "$($Permission.value) (Delegated)" }
            })
        $Template.PSObject.Properties.Add([psnoteproperty]::new('agentPermissions', $Names))
        $Template
    }

    return ([HttpResponseContext]@{
            StatusCode = [HttpStatusCode]::OK
            Body       = @($Templates | Sort-Object -Property displayName)
        })
}
