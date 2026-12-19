function Set-CIPPDBCacheExoTeamsProtectionPolicyRule {
    <#
    .SYNOPSIS
        Caches Exchange Online Teams protection policy rules

    .PARAMETER TenantFilter
        The tenant to cache Teams protection policy rule data for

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
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message 'Caching Teams protection policy rules' -sev Debug

        $TeamsProtectionPolicyRules = New-ExoRequest -tenantid $TenantFilter -cmdlet 'Get-TeamsProtectionPolicyRule'
        if ($TeamsProtectionPolicyRules) {
            $TeamsProtectionPolicyRuleArray = @($TeamsProtectionPolicyRules)
            Add-CIPPDbItem -TenantFilter $TenantFilter -Type 'ExoTeamsProtectionPolicyRule' -Data $TeamsProtectionPolicyRuleArray -AddCount
            Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message "Cached $($TeamsProtectionPolicyRuleArray.Count) Teams protection policy rules" -sev Debug
        } else {
            # The cmdlet succeeded with nothing returned: write the authoritative empty set so the
            # Count marker records a completed collection and stale rows are cleared.
            Add-CIPPDbItem -TenantFilter $TenantFilter -Type 'ExoTeamsProtectionPolicyRule' -Data @() -AddCount -ClearOnEmpty
            Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message 'Cached 0 Teams protection policy rules (none found)' -sev Debug
        }
        $TeamsProtectionPolicyRules = $null

    } catch {
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message "Failed to cache Teams protection policy rule data: $($_.Exception.Message)" -sev Error
    }
}
