function Set-CIPPDBCacheCsTeamsCallingPolicy {
    <#
    .SYNOPSIS
        Caches the Teams Global Calling Policy

    .DESCRIPTION
        Calls Get-CsTeamsCallingPolicy via New-TeamsRequestV2 and writes the
        result into the CippReportingDB under Type 'CsTeamsCallingPolicy'.

    .PARAMETER TenantFilter
        The tenant to cache the calling policy for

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
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message 'Caching Teams Calling Policy' -sev Debug

        $CallingPolicy = New-TeamsRequestV2 -TenantFilter $TenantFilter -Type 'TeamsCallingPolicy' -Action Get -Identity 'Global'

        if ($CallingPolicy) {
            $Data = @($CallingPolicy)
            Add-CIPPDbItem -TenantFilter $TenantFilter -Type 'CsTeamsCallingPolicy' -Data $Data -AddCount
            Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message 'Cached Teams Calling Policy' -sev Debug
        } else {
            # The request succeeded with nothing returned: write the authoritative empty set so the
            # Count marker records a completed collection and stale rows are cleared.
            Add-CIPPDbItem -TenantFilter $TenantFilter -Type 'CsTeamsCallingPolicy' -Data @() -AddCount -ClearOnEmpty
            Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message 'Cached 0 Teams Calling Policies (none found)' -sev Debug
        }
        $CallingPolicy = $null

    } catch {
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message "Failed to cache Teams Calling Policy: $($_.Exception.Message)" -sev Error
    }
}
