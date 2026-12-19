function Set-CIPPDBCacheGroupLifecyclePolicy {
    <#
    .SYNOPSIS
        Caches the Microsoft 365 group expiration (lifecycle) policy for a tenant

    .PARAMETER TenantFilter
        The tenant to cache the group lifecycle policy for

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
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message 'Caching group lifecycle policy' -sev Debug
        $Policies = New-GraphGetRequest -uri 'https://graph.microsoft.com/v1.0/groupLifecyclePolicies' -tenantid $TenantFilter
        Add-CIPPDbItem -TenantFilter $TenantFilter -Type 'GroupLifecyclePolicy' -Data @(@($Policies).Where({ $_.id })) -AddCount -ClearOnEmpty
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message 'Cached group lifecycle policy successfully' -sev Debug
    } catch {
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message "Failed to cache group lifecycle policy: $($_.Exception.Message)" -sev Error
    }
}
