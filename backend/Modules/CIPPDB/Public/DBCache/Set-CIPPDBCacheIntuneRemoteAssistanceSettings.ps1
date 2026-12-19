function Set-CIPPDBCacheIntuneRemoteAssistanceSettings {
    <#
    .SYNOPSIS
        Caches the Intune Remote Help settings for a tenant

    .DESCRIPTION
        Caches deviceManagement/remoteAssistanceSettings (remoteAssistanceState,
        allowSessionsToUnenrolledDevices, blockChat) used by the IntuneRemoteHelp standard.

    .PARAMETER TenantFilter
        The tenant to cache the Remote Help settings for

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
        # Two calls: one call would accept Intune OR Remote Help, the setting needs both.
        $Licensed = (Test-CIPPStandardLicense -StandardName 'IntuneRemoteAssistanceSettingsCache' -TenantFilter $TenantFilter -Preset Intune -SkipLog) -and
            (Test-CIPPStandardLicense -StandardName 'IntuneRemoteAssistanceSettingsCache' -TenantFilter $TenantFilter -RequiredCapabilities 'REMOTE_HELP' -SkipLog)
        if (-not $Licensed) {
            Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message 'Tenant does not have Intune and Remote Help licenses, skipping Remote Help settings cache' -sev Debug
            # A license skip is still a completed collection: record the authoritative empty set
            # so collect-on-miss does not re-run this collector forever on unlicensed tenants.
            Add-CIPPDbItem -TenantFilter $TenantFilter -Type 'IntuneRemoteAssistanceSettings' -Data @() -AddCount -ClearOnEmpty
            return
        }

        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message 'Caching Intune Remote Help settings' -sev Debug

        $Settings = New-GraphGetRequest -uri 'https://graph.microsoft.com/beta/deviceManagement/remoteAssistanceSettings' -tenantid $TenantFilter
        Add-CIPPDbItem -TenantFilter $TenantFilter -Type 'IntuneRemoteAssistanceSettings' -Data @($Settings) -AddCount
        $Settings = $null

        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message 'Cached Intune Remote Help settings successfully' -sev Debug
    } catch {
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message "Failed to cache Intune Remote Help settings: $($_.Exception.Message)" -sev Error
    }
}
