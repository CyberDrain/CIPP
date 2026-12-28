function Set-CIPPDBCacheDefenderDetectionRules {
    <#
    .SYNOPSIS
        Caches the Microsoft Defender XDR custom detection rules of a tenant

    .PARAMETER TenantFilter
        The tenant to cache rules for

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
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message 'Caching Defender custom detections' -sev Debug

        $Rules = @(Get-CIPPDefenderDetectionRule -TenantFilter $TenantFilter)

        $Rules | Add-CIPPDbItem -TenantFilter $TenantFilter -Type 'DefenderDetectionRules' -AddCount -ClearOnEmpty -ErrorAction Stop

        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message "Cached $($Rules.Count) Defender custom detections successfully" -sev Debug
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        if (Test-CIPPCacheCapabilityError -Message $_.Exception.Message) {
            Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message "Skipping Defender custom detection cache - the tenant is not set up for it: $($ErrorMessage.NormalizedError)" -sev Debug -LogData $ErrorMessage
            return
        }
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message "Failed to cache Defender custom detections: $($ErrorMessage.NormalizedError)" -sev Error -LogData $ErrorMessage
        throw
    }
}
