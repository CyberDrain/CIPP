function Set-CIPPDBCacheMFAState {
    <#
    .SYNOPSIS
        Caches MFA state for a tenant

    .PARAMETER TenantFilter
        The tenant to cache MFA state for

    .PARAMETER QueueId
        The queue ID to update with total tasks (optional)

    .PARAMETER OnDemand
        A user or API sync, not the nightly run: on a tenant without Entra ID P1 it also starts the
        per-user MFASignInMethods lookup, which runs at most once every 7 days
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$TenantFilter,
        [string]$QueueId,
        [switch]$OnDemand
    )

    try {
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message 'Caching MFA state' -sev Debug

        $Cached = 0
        Get-CIPPMFAState -TenantFilter $TenantFilter | ForEach-Object { $Cached++; $_ } | Add-CIPPDbItem -TenantFilter $TenantFilter -Type 'MFAState' -AddCount
        # Only an empty read clears everything: on other reads the switch would also delete an overlapping sync's rows
        if ($Cached -eq 0) { Add-CIPPDbItem -TenantFilter $TenantFilter -Type 'MFAState' -Data @() -AddCount -ClearOnEmpty }

        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message "Cached $Cached MFA state records successfully" -sev Debug
        if ($OnDemand) { Set-CIPPDBCacheMFASignInMethods -TenantFilter $TenantFilter -QueueId $QueueId }

    } catch {
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message "Failed to cache MFA state: $($_.Exception.Message)" -sev Error -LogData (Get-CippException -Exception $_)
    }
}
