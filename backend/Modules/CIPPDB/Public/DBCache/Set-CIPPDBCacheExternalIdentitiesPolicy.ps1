function Set-CIPPDBCacheExternalIdentitiesPolicy {
    <#
    .SYNOPSIS
        Caches the external identities policy for a tenant

    .PARAMETER TenantFilter
        The tenant to cache the external identities policy for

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
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message 'Caching external identities policy' -sev Debug
        $Policy = New-GraphGetRequest -uri 'https://graph.microsoft.com/beta/policies/externalIdentitiesPolicy' -tenantid $TenantFilter -AsApp $true
        Add-CIPPDbItem -TenantFilter $TenantFilter -Type 'ExternalIdentitiesPolicy' -Data @($Policy) -AddCount
        $Policy = $null
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message 'Cached external identities policy successfully' -sev Debug
    } catch {
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message "Failed to cache external identities policy: $($_.Exception.Message)" -sev Error
    }
}
