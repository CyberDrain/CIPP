function Set-CIPPDBCacheAppsAndServices {
    <#
    .SYNOPSIS
        Caches the organization's apps and services settings for a tenant

    .DESCRIPTION
        Apps and services settings are normally cached by Set-CIPPDBCacheSettings as part of its bulk request.
        This collector re-runs the same fetch and writes the same Type and row shape (the settings object)
        so the engine's on-miss Set-CIPPDBCache<Type> lookup resolves for 'AppsAndServices'.

    .PARAMETER TenantFilter
        The tenant to cache apps and services settings for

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
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message 'Caching apps and services settings' -sev Debug

        $AppsAndServices = New-GraphGetRequest -uri 'https://graph.microsoft.com/beta/admin/appsAndServices' -tenantid $TenantFilter
        if (-not $AppsAndServices.settings) { throw 'Graph returned no apps and services settings' }
        Add-CIPPDbItem -TenantFilter $TenantFilter -Type 'AppsAndServices' -Data @($AppsAndServices.settings) -AddCount
        $AppsAndServices = $null

        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message 'Cached apps and services settings successfully' -sev Debug

    } catch {
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message "Failed to cache apps and services settings: $($_.Exception.Message)" -sev Error
    }
}
