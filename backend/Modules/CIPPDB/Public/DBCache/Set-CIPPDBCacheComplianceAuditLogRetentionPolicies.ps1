function Set-CIPPDBCacheComplianceAuditLogRetentionPolicies {
    <#
    .SYNOPSIS
        Caches Purview audit log retention policies from the Security & Compliance endpoint (requires Audit Premium)

    .DESCRIPTION
        Uses the application token (-AsApp): the delegated GDAP identity is not granted the
        *-UnifiedAuditLogRetentionPolicy cmdlets. Policies being deleted are left out.

    .PARAMETER TenantFilter
        The tenant to cache audit log retention policies for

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
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message 'Caching audit log retention policies' -sev Debug
        $Policies = New-ExoRequest -tenantid $TenantFilter -cmdlet 'Get-UnifiedAuditLogRetentionPolicy' -Compliance -AsApp -Select 'Identity,Name,Description,RetentionDuration,Priority,RecordTypes,Operations,UserIds,Enabled,Mode,Guid' -ErrorAction Stop
        $Active = foreach ($Policy in @($Policies)) { if ($Policy -and $Policy.Mode -ne 'PendingDeletion') { $Policy } }
        Add-CIPPDbItem -TenantFilter $TenantFilter -Type 'ComplianceAuditLogRetentionPolicies' -Data @($Active) -AddCount -ClearOnEmpty
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message "Cached $(@($Active).Count) audit log retention policies" -sev Debug
        $Policies = $null
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message "Failed to cache audit log retention policies: $($ErrorMessage.NormalizedError)" -sev Warning -LogData $ErrorMessage
    }
}
