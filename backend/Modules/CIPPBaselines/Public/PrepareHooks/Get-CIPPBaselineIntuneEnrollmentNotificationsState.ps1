function Get-CIPPBaselineIntuneEnrollmentNotificationsState {
    <#
    .SYNOPSIS
        Prepare hook for IntuneEnrollmentNotifications: one assigned enrollment notification per chosen platform.
    .DESCRIPTION
        Grades each chosen platform as assigned, unassigned or missing. Platforms to create and
        unassigned notification ids to assign ride along on Current for the executor.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        $Item,
        $TenantFilter
    )

    $Configurations = @(Get-CIPPBaselineCacheRows -TenantFilter $TenantFilter -Type 'IntuneEnrollmentNotifications')
    if ($Configurations.Count -eq 0 -and -not (Test-CIPPBaselineCacheCollected -TenantFilter $TenantFilter -Type 'IntuneEnrollmentNotifications')) {
        return @{ Current = $null }
    }

    $StateByPlatform = @{}
    $UnassignedByPlatform = @{}
    foreach ($Row in $Configurations) {
        if ("$($Row.deviceEnrollmentConfigurationType)" -ne 'enrollmentNotificationsConfiguration') { continue }
        $Platform = "$($Row.platformType)"
        if (@($Row.assignments).Where({ $_ }).Count -gt 0) {
            $StateByPlatform[$Platform] = 'assigned'
        } elseif ($StateByPlatform[$Platform] -ne 'assigned') {
            $StateByPlatform[$Platform] = 'unassigned'
            if (-not $UnassignedByPlatform[$Platform]) { $UnassignedByPlatform[$Platform] = [System.Collections.Generic.List[string]]::new() }
            $UnassignedByPlatform[$Platform].Add("$($Row.id)")
        }
    }

    $Expected = [ordered]@{}
    $Current = [ordered]@{}
    $ToCreate = [System.Collections.Generic.List[string]]::new()
    $ToAssign = [System.Collections.Generic.List[string]]::new()
    foreach ($Choice in @($Item.Variables.platforms)) {
        $Platform = "$($Choice.value ?? $Choice)"
        if (-not $Platform -or $Expected.Contains($Platform)) { continue }
        $State = $StateByPlatform[$Platform] ?? 'missing'
        $Expected[$Platform] = 'assigned'
        $Current[$Platform] = $State
        if ($State -eq 'missing') { $ToCreate.Add($Platform) }
        if ($State -eq 'unassigned') { $ToAssign.AddRange($UnassignedByPlatform[$Platform]) }
    }

    $CurrentObject = [PSCustomObject]$Current
    $CurrentObject | Add-Member -NotePropertyMembers @{ platformsToCreate = @($ToCreate); notificationIdsToAssign = @($ToAssign) }
    @{ Expected = [PSCustomObject]$Expected; Current = $CurrentObject }
}
