function Invoke-ListAudienceTargets {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        Identity.Group.Read
    .DESCRIPTION
        Lists the groups audiences manage: for each tenant and audience, the group's id, the audience's id and name, and the group's kind. Pass a tenant for its groups, or AllTenants for every tenant's. Used to mark audience-managed groups wherever groups are listed.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)
    $TenantFilter = $Request.Query.tenantFilter

    try {
        $Lookup = Get-CIPPTenantLookup
        $Rows = if ($TenantFilter -and $TenantFilter -ne 'AllTenants') {
            Get-CIPPAudienceTarget -TenantFilter $TenantFilter
        } else {
            # One row per tenant and audience, so the whole table stays small.
            $Table = Get-CippTable -tablename 'AudienceTargets'
            Get-CIPPAzDataTableEntity @Table -Property 'PartitionKey', 'RowKey', 'GroupId', 'Kind'
        }
        $Audiences = Get-CIPPAudienceTemplate
        $Body = @(foreach ($Row in $Rows) {
                $Tenant = $Lookup["$($Row.PartitionKey)"]
                # A row with no group is a claim on a group still being created; a tenant CIPP no longer manages, or the user
                # cannot see, and an audience that no longer exists are left out.
                if (-not $Row.GroupId -or -not $Tenant -or -not $Audiences.ContainsKey("$($Row.RowKey)")) { continue }
                [PSCustomObject]@{
                    Tenant     = $Tenant.defaultDomainName
                    GroupId    = "$($Row.GroupId)"
                    AudienceId = "$($Row.RowKey)"
                    Audience   = "$($Audiences["$($Row.RowKey)"].name)"
                    Kind       = "$($Row.Kind)"
                }
            })
        $StatusCode = [HttpStatusCode]::OK
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        $Body = @{ Results = "Could not list the groups audiences manage: $($ErrorMessage.NormalizedError)" }
        $StatusCode = Get-CippErrorStatusCode -ErrorRecord $_
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = $Body
        })
}
