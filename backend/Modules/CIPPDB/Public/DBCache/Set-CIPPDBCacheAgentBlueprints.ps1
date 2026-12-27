function Set-CIPPDBCacheAgentBlueprints {
    <#
    .SYNOPSIS
        Caches a tenant's Entra agent identity blueprints

    .PARAMETER TenantFilter
        The tenant to cache agent blueprints for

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
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message 'Caching agent blueprints' -sev Debug
        # -ClearOnEmpty: a tenant whose last blueprint was deleted must not keep showing it.
        Add-CIPPDbItem -TenantFilter $TenantFilter -Type 'AgentBlueprints' -Data @(Get-CIPPAgentBlueprint -TenantFilter $TenantFilter) -AddCount -ClearOnEmpty
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message 'Cached agent blueprints successfully' -sev Debug
    } catch {
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message "Failed to cache agent blueprints: $($_.Exception.Message)" -sev Error
        throw
    }
}
