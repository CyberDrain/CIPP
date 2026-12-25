function Set-CIPPDBCacheWindows365ProvisioningPolicies {
    <#
    .SYNOPSIS
        Caches a tenant's Windows 365 provisioning policies, with their group assignments.
    .PARAMETER TenantFilter
        The tenant to cache Windows 365 provisioning policies for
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
            New-GraphGetRequest -uri 'https://graph.microsoft.com/beta/deviceManagement/virtualEndpoint/provisioningPolicies?$expand=assignments' -tenantid $TenantFilter -extraHeaders @{ Prefer = 'include-unknown-enum-members' }
        }
        Add-CIPPDbItem -TenantFilter $TenantFilter -Type 'Windows365ProvisioningPolicies' -Data @($Items) -AddCount -ClearOnEmpty
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message "Cached $(@($Items).Count) Windows 365 provisioning policies" -sev Debug
    } catch {
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message "Failed to cache Windows 365 provisioning policies: $($_.Exception.Message)" -sev Error -LogData (Get-CippException -Exception $_)
    }
}
