function Get-CIPPAudienceTarget {
    <#
    .SYNOPSIS
        The groups audiences manage in a tenant, from the AudienceTargets table.
    .DESCRIPTION
        One row per tenant and audience (PartitionKey = the tenant's customerId, RowKey = the audience GUID) holding the
        managed group's id (GroupId) and kind (security or mailEnabledSecurity). The group id is the only link between
        an audience and its group: renaming the group or editing its description does not change it. -AudienceId reads
        that audience's row; without it, every row for the tenant. A row with no GroupId is a claim New-CIPPAudienceGroup
        holds while it creates the group.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$TenantFilter,
        [string]$AudienceId
    )
    $Table = Get-CippTable -tablename 'AudienceTargets'
    $Partition = ConvertTo-CIPPODataFilterValue -Value (Get-CIPPTenantPartitionKey -TenantFilter $TenantFilter).Primary -Type String
    $Filter = if ($AudienceId) { "PartitionKey eq '$Partition' and RowKey eq '$(ConvertTo-CIPPODataFilterValue -Value $AudienceId -Type Guid)'" } else { "PartitionKey eq '$Partition'" }
    Get-CIPPAzDataTableEntity @Table -Filter $Filter -Property 'PartitionKey', 'RowKey', 'GroupId', 'Kind', 'Timestamp'
}
