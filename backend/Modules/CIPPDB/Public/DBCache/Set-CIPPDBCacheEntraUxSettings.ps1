function Set-CIPPDBCacheEntraUxSettings {
    <#
    .SYNOPSIS
        Caches the Entra admin center user experience settings for a tenant

    .PARAMETER TenantFilter
        The tenant to cache the Entra admin center settings for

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
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message 'Caching Entra admin center settings' -sev Debug
        $Settings = New-GraphGetRequest -uri 'https://graph.microsoft.com/beta/admin/entra/uxSetting' -tenantid $TenantFilter
        Add-CIPPDbItem -TenantFilter $TenantFilter -Type 'EntraUxSettings' -Data @($Settings) -AddCount
        $Settings = $null
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message 'Cached Entra admin center settings successfully' -sev Debug
    } catch {
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message "Failed to cache Entra admin center settings: $($_.Exception.Message)" -sev Error
    }
}
