function Set-CIPPDBCacheMDEOnboarding {
    <#
    .SYNOPSIS
        Caches MDE onboarding status for a tenant
    .PARAMETER TenantFilter
        The tenant to cache MDE onboarding status for
    .PARAMETER QueueId
        The queue ID to update with total tasks (optional)
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [String]$TenantFilter,
        [String]$QueueId
    )

    try {
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message 'Caching MDE onboarding status' -sev Debug

        # A tenant with no connector is notSetUp; unavailable without an id means the read failed
        try {
            $Connector = Get-CIPPMDEConnector -TenantFilter $TenantFilter
            $ReadSucceeded = $true
        } catch {
            $Connector = $null
            $ReadSucceeded = $false
            Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message "Failed to read the Defender connector: $(Get-NormalizedError -Message $_.Exception.Message)" -sev Warning
        }
        if ($Connector) {
            $Connector | Add-Member -NotePropertyName 'Tenant'       -NotePropertyValue $TenantFilter -Force
            $Connector | Add-Member -NotePropertyName 'RowKey'       -NotePropertyValue 'MDEOnboarding' -Force
            $Connector | Add-Member -NotePropertyName 'PartitionKey' -NotePropertyValue $TenantFilter -Force
            $Result = @($Connector)
        } else {
            $Result = @(
                [PSCustomObject]@{
                    Tenant       = $TenantFilter
                    partnerState = if ($ReadSucceeded) { 'notSetUp' } else { 'unavailable' }
                    RowKey       = 'MDEOnboarding'
                    PartitionKey = $TenantFilter
                }
            )
        }

        # Verification can run before the five-minute cleanup margin expires on the old, id-less row.
        Add-CIPPDbItem -TenantFilter $TenantFilter -Type 'MDEOnboarding' -Data @($Result) -AddCount -ClearOnEmpty:$ReadSucceeded

        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message 'Cached MDE onboarding status successfully' -sev Debug
    } catch {
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message "Failed to cache MDE onboarding status: $($_.Exception.Message)" -sev Error -LogData (Get-CippException -Exception $_)
    }
}
