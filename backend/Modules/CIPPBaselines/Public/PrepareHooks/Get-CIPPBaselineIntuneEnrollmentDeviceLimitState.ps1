function Get-CIPPBaselineIntuneEnrollmentDeviceLimitState {
    <#
    .SYNOPSIS
        Prepare hook for IntuneEnrollmentDeviceLimit: the default device limit restriction.
    .DESCRIPTION
        The default restriction is the 'limit' configuration with the lowest priority (0). Its
        id carries the tenant's Intune account GUID, so it rides along on Current for the executor.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        $Item,
        $TenantFilter
    )

    $Configurations = @(Get-CIPPBaselineCacheRows -TenantFilter $TenantFilter -Type 'DeviceEnrollmentConfigurations')
    $Config = $null
    foreach ($Row in $Configurations) {
        if ("$($Row.deviceEnrollmentConfigurationType)" -ne 'limit') { continue }
        if (-not $Config -or [int]$Row.priority -lt [int]$Config.priority) { $Config = $Row }
    }
    if (-not $Config) { return @{ Current = $null } }

    @{
        Expected = [PSCustomObject]@{ limit = [int]"$($Item.Variables.limit)" }
        Current  = [PSCustomObject]@{
            limit           = $(if ($null -eq $Config.limit) { -1 } else { [int]$Config.limit })
            configurationId = "$($Config.id)"
        }
    }
}
