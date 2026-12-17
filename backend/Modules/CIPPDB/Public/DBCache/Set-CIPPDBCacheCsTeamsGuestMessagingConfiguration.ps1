function Set-CIPPDBCacheCsTeamsGuestMessagingConfiguration {
    <#
    .SYNOPSIS
        Caches the Teams Guest Messaging Configuration (Global)

    .DESCRIPTION
        Calls the Teams ConfigAPI (TeamsGuestMessagingConfiguration) via New-TeamsRequestV2 and
        writes the result into the CippReportingDB under Type 'CsTeamsGuestMessagingConfiguration'.

    .PARAMETER TenantFilter
        The tenant to cache the guest messaging configuration for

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
        $GuestConfig = New-TeamsRequestV2 -TenantFilter $TenantFilter -Type 'TeamsGuestMessagingConfiguration' -Action Get -Identity 'Global'

        if ($GuestConfig) {
            Add-CIPPDbItem -TenantFilter $TenantFilter -Type 'CsTeamsGuestMessagingConfiguration' -Data @($GuestConfig) -AddCount
        } else {
            Add-CIPPDbItem -TenantFilter $TenantFilter -Type 'CsTeamsGuestMessagingConfiguration' -Data @() -AddCount -ClearOnEmpty
        }
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message 'Cached Teams Guest Messaging Configuration' -sev Debug
    } catch {
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message "Failed to cache Teams Guest Messaging Configuration: $($_.Exception.Message)" -sev Error
    }
}
