function Get-CIPPBaselineWindows365UserSettingState {
    <#
    .SYNOPSIS
        Prepare hook for Windows365UserSetting: one named Windows 365 user setting.
    .DESCRIPTION
        Finds the user setting by name in the Windows 365 user settings cache and grades local admin, self-service
        reset, the restore point frequency and user restore. Windows 365 reports a 12 hour frequency as 'default'
        when it was never changed, so that grades as twelveHours. The frequency and groups grade
        only when the baseline sets them.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        $Item,
        $TenantFilter
    )

    $Settings = @(Get-CIPPBaselineCacheRows -TenantFilter $TenantFilter -Type 'Windows365UserSettings')
    if ($Settings.Count -eq 0 -and -not (Test-CIPPBaselineCacheCollected -TenantFilter $TenantFilter -Type 'Windows365UserSettings')) {
        return @{ Current = $null }
    }

    $V = $Item.Variables
    $DisplayName = "$($V.DisplayName.value ?? $V.DisplayName)"
    if ([string]::IsNullOrWhiteSpace($DisplayName)) { return @{ Current = $null; ConfigError = $true } }
    $Object = $null
    foreach ($Row in $Settings) { if ("$($Row.displayName)" -eq $DisplayName) { $Object = $Row; break } }

    $Frequency = "$($V.RestorePointFrequency.value ?? $V.RestorePointFrequency)"
    $CurrentFrequency = "$($Object.restorePointSetting.frequencyType)"
    if ($CurrentFrequency -eq 'default') { $CurrentFrequency = 'twelveHours' }

    $Expected = [ordered]@{
        settingExists         = $true
        localAdminEnabled     = $V.LocalAdminEnabled -eq $true
        resetEnabled          = $V.ResetEnabled -eq $true
        userRestoreEnabled    = $V.UserRestoreEnabled -eq $true
    }
    if ($Frequency) { $Expected.restorePointFrequency = $Frequency }
    $Current = [ordered]@{
        settingExists         = $null -ne $Object
        localAdminEnabled     = $Object.localAdminEnabled -eq $true
        resetEnabled          = $Object.resetEnabled -eq $true
        restorePointFrequency = $CurrentFrequency
        userRestoreEnabled    = $Object.restorePointSetting.userRestoreEnabled -eq $true
    }

    $Groups = if ($V.Groups) { Get-CIPPBaselineAssignmentGroupState -TenantFilter $TenantFilter -Groups $V.Groups -AssignedGroupIds @($Object.assignments.target.groupId) }
    if ($Groups.NoDataReason) { return @{ Current = $null; NoDataReason = $Groups.NoDataReason; ConfigError = $Groups.ConfigError } }
    if ($Groups) {
        $Expected.groups = $Groups.Expected
        $Current.groups = $Groups.Current
    }

    $Current = [PSCustomObject]$Current
    $Current | Add-Member -NotePropertyName 'groupIds' -NotePropertyValue $Groups.GroupIds
    @{ Expected = [PSCustomObject]$Expected; Current = $Current }
}
