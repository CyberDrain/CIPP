function Set-CIPPDBCacheCsTeamsGuestMeetingConfiguration {
    <#
    .SYNOPSIS
        Caches the Teams Guest Meeting Configuration (Global)

    .DESCRIPTION
        Calls the Teams ConfigAPI (TeamsGuestMeetingConfiguration) via New-TeamsRequestV2 and
        writes the result into the CippReportingDB under Type 'CsTeamsGuestMeetingConfiguration'.

    .PARAMETER TenantFilter
        The tenant to cache the guest meeting configuration for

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
        $GuestConfig = New-TeamsRequestV2 -TenantFilter $TenantFilter -Type 'TeamsGuestMeetingConfiguration' -Action Get -Identity 'Global'

        if ($GuestConfig) {
            Add-CIPPDbItem -TenantFilter $TenantFilter -Type 'CsTeamsGuestMeetingConfiguration' -Data @($GuestConfig) -AddCount
        } else {
            Add-CIPPDbItem -TenantFilter $TenantFilter -Type 'CsTeamsGuestMeetingConfiguration' -Data @() -AddCount -ClearOnEmpty
        }
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message 'Cached Teams Guest Meeting Configuration' -sev Debug
    } catch {
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message "Failed to cache Teams Guest Meeting Configuration: $($_.Exception.Message)" -sev Error
    }
}
