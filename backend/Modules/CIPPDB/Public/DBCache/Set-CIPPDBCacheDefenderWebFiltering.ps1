function Set-CIPPDBCacheDefenderWebFiltering {
    <#
    .SYNOPSIS
        Caches a tenant's Defender web content filtering policies
    .DESCRIPTION
        Stores one row per tenant: status 'ok' with the policies, or 'unavailable' with the reason. A failed read
        replaces the earlier row, so old policies are never taken as the current ones. A tenant without Defender for
        Endpoint or Defender for Business is not asked and stores no row. defenderForBusiness tells the baseline that the
        tenant may hold one policy only.

    .PARAMETER TenantFilter
        The tenant to cache the policies for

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
        $Capabilities = Get-CIPPTenantCapabilities -TenantFilter $TenantFilter
        if (-not ($Capabilities.MDE_SMB -or $Capabilities.WINDEFATP -or $Capabilities.MDE_LITE)) {
            Add-CIPPDbItem -TenantFilter $TenantFilter -Type 'DefenderWebFiltering' -Data @() -AddCount -ClearOnEmpty
            return
        }
        $Read = Get-CIPPDefenderWebFilteringPolicy -TenantFilter $TenantFilter
        $Row = [pscustomobject]@{ id = 'DefenderWebFiltering'; status = 'ok'; error = $null; portalHost = $Read.portalHost; defenderForBusiness = [bool]$Capabilities.MDE_SMB; policies = @($Read.policies) }
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message "Failed to read the Defender web content filtering policies: $($ErrorMessage.NormalizedError)" -sev Warning -LogData $ErrorMessage
        # The last known host is kept: it is the first one tried next time
        $Previous = @(New-CIPPDbRequest -TenantFilter $TenantFilter -Type 'DefenderWebFiltering')[0]
        $Row = [pscustomobject]@{ id = 'DefenderWebFiltering'; status = 'unavailable'; error = $ErrorMessage.NormalizedError; portalHost = $Previous.portalHost; policies = @() }
    }

    Add-CIPPDbItem -TenantFilter $TenantFilter -Type 'DefenderWebFiltering' -Data @($Row) -AddCount -ErrorAction Stop
}
