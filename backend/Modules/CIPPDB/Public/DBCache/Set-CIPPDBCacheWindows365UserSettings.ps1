function Set-CIPPDBCacheWindows365UserSettings {
    <#
    .SYNOPSIS
        Caches a tenant's Windows 365 user settings, with their group assignments.
    .PARAMETER TenantFilter
        The tenant to cache Windows 365 user settings for
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$TenantFilter,
        [string]$QueueId
    )

    try {
        # Microsoft refuses Cloud PC requests from a tenant without Windows 365; an empty set still counts as collected.
        $Items = if (Test-CIPPTenantHasWindows365 -TenantFilter $TenantFilter) {
            New-GraphGetRequest -uri 'https://graph.microsoft.com/beta/deviceManagement/virtualEndpoint/userSettings?$expand=assignments' -tenantid $TenantFilter
        }
        Add-CIPPDbItem -TenantFilter $TenantFilter -Type 'Windows365UserSettings' -Data @($Items) -AddCount -ClearOnEmpty
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message "Cached $(@($Items).Count) Windows 365 user settings" -sev Debug
    } catch {
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message "Failed to cache Windows 365 user settings: $($_.Exception.Message)" -sev Error -LogData (Get-CippException -Exception $_)
    }
}
