function Set-CIPPDBCacheApps {
    <#
    .SYNOPSIS
        Caches all application registrations for a tenant

    .PARAMETER TenantFilter
        The tenant to cache applications for

    .PARAMETER QueueId
        The queue ID to update with total tasks (optional)
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$TenantFilter,
        [string]$QueueId
    )

    try {
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message 'Caching applications' -sev Debug

        $Read = @{}
        New-GraphGetRequest -uri 'https://graph.microsoft.com/beta/applications?$top=999&expand=owners' -tenantid $TenantFilter -Stream | & { process { $Read.Any = $true; $_ } } |
            Add-CIPPDbItem -TenantFilter $TenantFilter -Type 'Apps' -AddCount
        # Only an empty read clears everything: on other reads the switch would also delete an overlapping sync's rows
        if (-not $Read.Any) { Add-CIPPDbItem -TenantFilter $TenantFilter -Type 'Apps' -Data @() -AddCount -ClearOnEmpty }

        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message 'Cached applications successfully' -sev Debug

    } catch {
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter `
            -message "Failed to cache applications: $($_.Exception.Message)" -sev Error
    }
}
