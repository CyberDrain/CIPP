function Invoke-ListAccountMonitorKnownLocations {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        Identity.User.Read
    .SYNOPSIS
        Lists the sign-in locations Account Monitoring has learned for each account in a tenant.
    .DESCRIPTION
        Lists one row per account and address for one tenant: the address, its country and network, when the account first and last signed in from it, and how often. A sign-in from an address that is not in this list is new for the account.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $TenantFilter = $Request.Query.tenantFilter

    try {
        $Table = Get-CIPPTable -TableName 'AccountMonitorBaseline'
        $CustomerId = (Get-CIPPTenantPartitionKey -TenantFilter $TenantFilter).Primary
        $Body = @(foreach ($Row in Get-CIPPAzDataTableEntity @Table -Filter "PartitionKey eq '$($CustomerId -replace "'", "''")'" -Property PartitionKey, RowKey, UserPrincipalName, Data) {
                $Known = ([string]$Row.Data | ConvertFrom-Json -AsHashtable).IPs
                foreach ($Address in $Known.PSBase.Keys) {
                    [pscustomobject]@{
                        UserPrincipalName = if ($Row.UserPrincipalName) { $Row.UserPrincipalName } else { $Row.RowKey }
                        Address           = $Address
                        Country           = $Known[$Address].Country
                        Network           = if ($Known[$Address].ASN) { "AS$($Known[$Address].ASN)" }
                        FirstSeen         = [datetimeoffset]::FromUnixTimeSeconds([long]$Known[$Address].FirstSeen).UtcDateTime.ToString('o')
                        LastSeen          = [datetimeoffset]::FromUnixTimeSeconds([long]$Known[$Address].LastSeen).UtcDateTime.ToString('o')
                        SignIns           = $Known[$Address].SignIns
                    }
                }
            })
        $StatusCode = [HttpStatusCode]::OK
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        $Body = @{ Results = "Failed to list the known sign-in locations: $($ErrorMessage.NormalizedError)" }
        $StatusCode = [HttpStatusCode]::InternalServerError
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = $Body
        })
}
