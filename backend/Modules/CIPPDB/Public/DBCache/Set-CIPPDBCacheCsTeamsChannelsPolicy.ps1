function Set-CIPPDBCacheCsTeamsChannelsPolicy {
    <#
    .SYNOPSIS
        Caches the Teams Channels Policy (Global)

    .DESCRIPTION
        Calls the Teams ConfigAPI (TeamsChannelsPolicy) via New-TeamsRequestV2 and writes the
        result into the CippReportingDB under Type 'CsTeamsChannelsPolicy'.

    .PARAMETER TenantFilter
        The tenant to cache the Teams channels policy for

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
        $Config = New-TeamsRequestV2 -TenantFilter $TenantFilter -Type 'TeamsChannelsPolicy' -Action Get -Identity 'Global'

        if ($Config) {
            Add-CIPPDbItem -TenantFilter $TenantFilter -Type 'CsTeamsChannelsPolicy' -Data @($Config) -AddCount
        } else {
            Add-CIPPDbItem -TenantFilter $TenantFilter -Type 'CsTeamsChannelsPolicy' -Data @() -AddCount -ClearOnEmpty
        }
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message 'Cached Teams Channels Policy' -sev Debug
    } catch {
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message "Failed to cache Teams Channels Policy: $($_.Exception.Message)" -sev Error
    }
}
