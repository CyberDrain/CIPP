function Set-CIPPDBCacheCopilotSpendingPolicies {
    <#
    .SYNOPSIS
        Caches Copilot Cost Management spending policies for a tenant

    .PARAMETER TenantFilter
        The tenant to cache spending policies for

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
        $Policies = @(Get-CIPPCopilotSpendingPolicy -TenantFilter $TenantFilter)
        # Written even when empty so the type counts as collected.
        Add-CIPPDbItem -TenantFilter $TenantFilter -Type 'CopilotSpendingPolicies' -Data $Policies -AddCount -ClearOnEmpty
        $Policies = $null
    } catch {
        # Tenants without Copilot cost management fail here; the last good rows are kept.
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message "Failed to cache Copilot spending policies: $($_.Exception.Message)" -sev Debug
    }
}
