function Set-CIPPDBCacheIntuneEnrollmentNotifications {
    <#
    .SYNOPSIS
        Caches Intune enrollment notifications with their assignments.
    .DESCRIPTION
        The unfiltered deviceEnrollmentConfigurations list leaves enrollment notifications out; they
        are only returned when the list is filtered to their configuration type.
    .PARAMETER TenantFilter
        The tenant to cache enrollment notifications for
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
        $Notifications = New-GraphGetRequest -tenantid $TenantFilter -uri "https://graph.microsoft.com/beta/deviceManagement/deviceEnrollmentConfigurations?`$expand=assignments&`$filter=deviceEnrollmentConfigurationType eq 'EnrollmentNotificationsConfiguration'"
        Add-CIPPDbItem -TenantFilter $TenantFilter -Type 'IntuneEnrollmentNotifications' -Data @($Notifications) -AddCount -ClearOnEmpty
    } catch {
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message "Failed to cache Intune enrollment notifications: $($_.Exception.Message)" -sev Error
        throw
    }
}
