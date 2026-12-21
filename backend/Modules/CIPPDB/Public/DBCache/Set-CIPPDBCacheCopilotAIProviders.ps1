function Set-CIPPDBCacheCopilotAIProviders {
    <#
    .SYNOPSIS
        Caches the Copilot Anthropic and flex routing settings for a tenant

    .PARAMETER TenantFilter
        The tenant to cache the settings for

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
        Add-CIPPDbItem -TenantFilter $TenantFilter -Type 'CopilotAIProviders' -Data @(Get-CIPPCopilotAIProvider -TenantFilter $TenantFilter) -AddCount
    } catch {
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message "Failed to cache Copilot AI provider settings: $($_.Exception.Message)" -sev Warning
    }
}
