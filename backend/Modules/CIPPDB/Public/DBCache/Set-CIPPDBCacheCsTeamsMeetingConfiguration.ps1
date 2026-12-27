function Set-CIPPDBCacheCsTeamsMeetingConfiguration {
    <#
    .SYNOPSIS
        Caches the tenant-wide Teams Meeting Configuration

    .DESCRIPTION
        Calls the Teams ConfigAPI (TeamsMeetingConfiguration) via New-TeamsRequestV2 and writes the
        result into the CippReportingDB under Type 'CsTeamsMeetingConfiguration'.

    .PARAMETER TenantFilter
        The tenant to cache the Teams meeting configuration for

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
        $Config = New-TeamsRequestV2 -TenantFilter $TenantFilter -Type 'TeamsMeetingConfiguration' -Action Get -Identity 'Global'

        if ($Config) {
            Add-CIPPDbItem -TenantFilter $TenantFilter -Type 'CsTeamsMeetingConfiguration' -Data @($Config) -AddCount
        } else {
            Add-CIPPDbItem -TenantFilter $TenantFilter -Type 'CsTeamsMeetingConfiguration' -Data @() -AddCount -ClearOnEmpty
        }
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message 'Cached Teams Meeting Configuration' -sev Debug
    } catch {
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message "Failed to cache Teams Meeting Configuration: $($_.Exception.Message)" -sev Error
    }
}
