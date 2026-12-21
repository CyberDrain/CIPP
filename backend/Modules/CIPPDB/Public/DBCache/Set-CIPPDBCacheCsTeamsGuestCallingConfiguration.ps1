function Set-CIPPDBCacheCsTeamsGuestCallingConfiguration {
    <#
    .SYNOPSIS
        Caches the Teams Guest Calling Configuration (Global)

    .DESCRIPTION
        Calls the Teams ConfigAPI (TeamsGuestCallingConfiguration) via New-TeamsRequestV2 and
        writes the result into the CippReportingDB under Type 'CsTeamsGuestCallingConfiguration'.

    .PARAMETER TenantFilter
        The tenant to cache the guest calling configuration for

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
        $GuestConfig = New-TeamsRequestV2 -TenantFilter $TenantFilter -Type 'TeamsGuestCallingConfiguration' -Action Get -Identity 'Global'

        if ($GuestConfig) {
            Add-CIPPDbItem -TenantFilter $TenantFilter -Type 'CsTeamsGuestCallingConfiguration' -Data @($GuestConfig) -AddCount
        } else {
            Add-CIPPDbItem -TenantFilter $TenantFilter -Type 'CsTeamsGuestCallingConfiguration' -Data @() -AddCount -ClearOnEmpty
        }
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message 'Cached Teams Guest Calling Configuration' -sev Debug
    } catch {
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message "Failed to cache Teams Guest Calling Configuration: $($_.Exception.Message)" -sev Error
    }
}
