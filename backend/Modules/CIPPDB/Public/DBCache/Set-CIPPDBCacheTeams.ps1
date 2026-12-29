function Set-CIPPDBCacheTeams {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$TenantFilter,

        [string]$QueueId
    )

    try {
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message 'Caching Teams list' -sev Debug

        # Streamed straight into the writer: the rows are read back from table storage in RowKey
        # order, so sorting here never reached a consumer (Get-CIPPTeamsReport re-sorts by
        # displayName itself on the AllTenants path). Sort-Object is also fully blocking, so it
        # held every team in memory and defeated streaming.
        $Read = @{}
        New-GraphGetRequest -uri "https://graph.microsoft.com/beta/groups?`$filter=resourceProvisioningOptions/Any(x:x eq 'Team')&`$select=id,displayName,description,visibility,mailNickname" -tenantid $TenantFilter -Stream | & { process { $Read.Any = $true; $_ } } |
            Add-CIPPDbItem -TenantFilter $TenantFilter -Type 'Teams' -AddCount
        # Only an empty read clears everything: on other reads the switch would also delete an overlapping sync's rows
        if (-not $Read.Any) { Add-CIPPDbItem -TenantFilter $TenantFilter -Type 'Teams' -Data @() -AddCount -ClearOnEmpty }
    } catch {
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message "Failed to cache Teams list: $($_.Exception.Message)" -sev Error -LogData (Get-CippException -Exception $_)
    }
}
