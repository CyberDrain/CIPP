function Set-CIPPDBCacheExoEmailTenantSettings {
    <#
    .SYNOPSIS
        Caches Exchange Online email tenant settings

    .PARAMETER TenantFilter
        The tenant to cache email tenant settings data for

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
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message 'Caching email tenant settings' -sev Debug

        $EmailTenantSettings = New-ExoRequest -tenantid $TenantFilter -cmdlet 'Get-EmailTenantSettings'
        if ($EmailTenantSettings) {
            $EmailTenantSettingsArray = @($EmailTenantSettings)
            Add-CIPPDbItem -TenantFilter $TenantFilter -Type 'ExoEmailTenantSettings' -Data $EmailTenantSettingsArray -AddCount
            Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message "Cached $($EmailTenantSettingsArray.Count) email tenant settings" -sev Debug
        } else {
            # The cmdlet succeeded with nothing returned: write the authoritative empty set so the
            # Count marker records a completed collection and stale rows are cleared.
            Add-CIPPDbItem -TenantFilter $TenantFilter -Type 'ExoEmailTenantSettings' -Data @() -AddCount -ClearOnEmpty
            Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message 'Cached 0 email tenant settings (none found)' -sev Debug
        }
        $EmailTenantSettings = $null

    } catch {
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message "Failed to cache email tenant settings data: $($_.Exception.Message)" -sev Error
    }
}
