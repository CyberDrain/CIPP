function Set-CIPPDBCacheCsTeamsEnhancedEncryptionPolicy {
    <#
    .SYNOPSIS
        Caches the Teams Enhanced Encryption Policy (Global)

    .DESCRIPTION
        Calls the Teams ConfigAPI (TeamsEnhancedEncryptionPolicy) via New-TeamsRequestV2 and writes the
        result into the CippReportingDB under Type 'CsTeamsEnhancedEncryptionPolicy'.

    .PARAMETER TenantFilter
        The tenant to cache the Teams enhanced encryption policy for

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
        $Config = New-TeamsRequestV2 -TenantFilter $TenantFilter -Type 'TeamsEnhancedEncryptionPolicy' -Action Get -Identity 'Global'

        if ($Config) {
            Add-CIPPDbItem -TenantFilter $TenantFilter -Type 'CsTeamsEnhancedEncryptionPolicy' -Data @($Config) -AddCount
        } else {
            Add-CIPPDbItem -TenantFilter $TenantFilter -Type 'CsTeamsEnhancedEncryptionPolicy' -Data @() -AddCount -ClearOnEmpty
        }
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message 'Cached Teams Enhanced Encryption Policy' -sev Debug
    } catch {
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message "Failed to cache Teams Enhanced Encryption Policy: $($_.Exception.Message)" -sev Error
    }
}
