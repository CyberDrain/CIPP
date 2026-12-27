function Set-CIPPDBCacheCsOnlineVoicemailPolicy {
    <#
    .SYNOPSIS
        Caches the Teams Online Voicemail Policy (Global)

    .DESCRIPTION
        Calls the Teams ConfigAPI (OnlineVoicemailPolicy) via New-TeamsRequestV2 and writes the
        result into the CippReportingDB under Type 'CsOnlineVoicemailPolicy'.

    .PARAMETER TenantFilter
        The tenant to cache the Teams online voicemail policy for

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
        $Config = New-TeamsRequestV2 -TenantFilter $TenantFilter -Type 'OnlineVoicemailPolicy' -Action Get -Identity 'Global'

        if ($Config) {
            Add-CIPPDbItem -TenantFilter $TenantFilter -Type 'CsOnlineVoicemailPolicy' -Data @($Config) -AddCount
        } else {
            Add-CIPPDbItem -TenantFilter $TenantFilter -Type 'CsOnlineVoicemailPolicy' -Data @() -AddCount -ClearOnEmpty
        }
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message 'Cached Teams Online Voicemail Policy' -sev Debug
    } catch {
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message "Failed to cache Teams Online Voicemail Policy: $($_.Exception.Message)" -sev Error
    }
}
