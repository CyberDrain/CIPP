function Set-CIPPDBCacheExoCASMailboxPlans {
    <#
    .SYNOPSIS
        Caches Exchange Online CAS mailbox plans

    .PARAMETER TenantFilter
        The tenant to cache CAS mailbox plans for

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
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message 'Caching Exchange CAS mailbox plans' -sev Debug
        $Plans = @(New-ExoRequest -tenantid $TenantFilter -cmdlet 'Get-CASMailboxPlan')
        Add-CIPPDbItem -TenantFilter $TenantFilter -Type 'ExoCASMailboxPlans' -Data $Plans -AddCount -ClearOnEmpty
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message "Cached $($Plans.Count) CAS mailbox plans" -sev Debug
    } catch {
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message "Failed to cache CAS mailbox plans: $($_.Exception.Message)" -sev Error
    }
}
