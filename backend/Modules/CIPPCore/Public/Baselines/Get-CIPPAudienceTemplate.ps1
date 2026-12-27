function Get-CIPPAudienceTemplate {
    <#
    .SYNOPSIS
        Saved audience templates, keyed by GUID.
    .DESCRIPTION
        Returns a hashtable GUID -> template (GUID, name, description, rules per member type) from the templates
        table. -Id reads one template. With -TenantFilter, tenant variables (%variable%) in the rules are filled in for that tenant. A row
        whose JSON does not parse is skipped.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        [string]$Id,
        [string]$TenantFilter
    )
    $Table = Get-CippTable -tablename 'templates'
    $Filter = if ($Id) { "PartitionKey eq 'AudienceTemplate' and RowKey eq '{0}'" -f (ConvertTo-CIPPODataFilterValue -Value $Id -Type Guid) } else { "PartitionKey eq 'AudienceTemplate'" }
    $Templates = @{}
    foreach ($Row in Get-CIPPAzDataTableEntity @Table -Filter $Filter -Property 'PartitionKey', 'RowKey', 'JSON') {
        try {
            $Json = $Row.JSON
            if ($TenantFilter -and $Json.Contains('%')) { $Json = Get-CIPPTextReplacement -TenantFilter $TenantFilter -Text $Json -EscapeForJson }
            $Templates[$Row.RowKey] = [CIPP.CippJson]::ConvertFromJson($Json, $null)
        } catch {
            Write-Information "Skipping audience template $($Row.RowKey): $($_.Exception.Message)"
        }
    }
    $Templates
}
