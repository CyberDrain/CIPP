function Test-CippPrivilegedGroup {
    <#
    .SYNOPSIS
        Whether adding a member or owner to a group gives them admin access, so only a caller who may manage privileged
        users may do it.
    .DESCRIPTION
        True for a group that holds Entra roles; for AdminAgents and HelpdeskAgents, which give admin roles in every
        customer with a partner relationship; for the GDAP role groups CIPP mapped; and for the groups mapped to CIPP
        roles, whose members the user sync gives that CIPP role. Group ids are unique across tenants, so the mapped
        groups are matched by id alone.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        [string]$GroupId,
        [string]$DisplayName,
        [bool]$IsAssignableToRole
    )
    if ($IsAssignableToRole -or $DisplayName -in @('AdminAgents', 'HelpdeskAgents')) { return $true }
    if (-not $GroupId) { return $false }
    $Id = ConvertTo-CIPPODataFilterValue -Value $GroupId
    $GdapRolesTable = Get-CIPPTable -TableName 'GDAPRoles'
    if (Get-CIPPAzDataTableEntity @GdapRolesTable -Filter "PartitionKey eq 'Roles' and GroupId eq '$Id'") { return $true }
    $AccessRoleGroupsTable = Get-CIPPTable -TableName 'AccessRoleGroups'
    return [bool](Get-CIPPAzDataTableEntity @AccessRoleGroupsTable -Filter "PartitionKey eq 'AccessRoleGroups' and GroupId eq '$Id'")
}
