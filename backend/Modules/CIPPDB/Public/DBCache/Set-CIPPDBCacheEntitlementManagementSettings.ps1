function Set-CIPPDBCacheEntitlementManagementSettings {
    <#
    .SYNOPSIS
        Caches the entitlement management settings for a tenant

    .PARAMETER TenantFilter
        The tenant to cache the entitlement management settings for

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
        if ((Test-CIPPStandardLicense -StandardName 'EntitlementManagementSettingsCache' -TenantFilter $TenantFilter -Preset PIM -SkipLog) -eq $false) {
            Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message 'Tenant is not licensed for entitlement management (Entra ID P2 or ID Governance), skipping' -sev Debug
            Add-CIPPDbItem -TenantFilter $TenantFilter -Type 'EntitlementManagementSettings' -Data @() -AddCount -ClearOnEmpty
            return
        }
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message 'Caching entitlement management settings' -sev Debug
        $Settings = New-GraphGetRequest -uri 'https://graph.microsoft.com/v1.0/identityGovernance/entitlementManagement/settings' -tenantid $TenantFilter -AsApp $true
        Add-CIPPDbItem -TenantFilter $TenantFilter -Type 'EntitlementManagementSettings' -Data @($Settings) -AddCount
        $Settings = $null
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message 'Cached entitlement management settings successfully' -sev Debug
    } catch {
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message "Failed to cache entitlement management settings: $($_.Exception.Message)" -sev Error
    }
}
