function Set-CIPPDBCacheCompliancePolicyConfig {
    <#
    .SYNOPSIS
        Caches the Purview policy configuration (Get-PolicyConfig) from the Security & Compliance endpoint

    .PARAMETER TenantFilter
        The tenant to cache the policy configuration for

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
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message 'Caching compliance policy configuration' -sev Debug
        $PolicyConfig = New-ExoRequest -tenantid $TenantFilter -cmdlet 'Get-PolicyConfig' -Compliance -Select 'Identity,EnableLabelCoauth,EnableSpoAipMigration,PurviewLabelConsent,EnableSensitivityLabelingForPdf' -ErrorAction Stop
        Add-CIPPDbItem -TenantFilter $TenantFilter -Type 'CompliancePolicyConfig' -Data @($PolicyConfig) -AddCount -ClearOnEmpty
        $PolicyConfig = $null
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message 'Cached compliance policy configuration' -sev Debug
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message "Failed to cache compliance policy configuration: $($ErrorMessage.NormalizedError)" -sev Warning -LogData $ErrorMessage
    }
}
