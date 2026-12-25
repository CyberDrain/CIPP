function Get-CIPPBaselineEntitlementManagementExternalUsersState {
    <#
    .SYNOPSIS
        Prepare hook for EntitlementManagementExternalUsers: the external user lifecycle settings.
    .DESCRIPTION
        Grades the lifecycle action, and the days before removal only when the action removes the
        user: Graph keeps the stored duration unchanged for the other actions, so grading it there
        would be drift no write can fix.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        $Item,
        $TenantFilter
    )

    $Settings = @(Get-CIPPBaselineCacheRows -TenantFilter $TenantFilter -Type 'EntitlementManagementSettings')[0]
    if (-not $Settings) { return @{ Current = $null } }

    $Action = "$($Item.Variables.lifecycleAction.value ?? $Item.Variables.lifecycleAction)"
    $Expected = [ordered]@{ externalUserLifecycleAction = $Action }
    $Current = [ordered]@{ externalUserLifecycleAction = "$($Settings.externalUserLifecycleAction)" }
    if ($Action -eq 'blockSignInAndDelete') {
        $Expected['durationUntilExternalUserDeletedAfterBlocked'] = "P$([int]"$($Item.Variables.deleteAfterDays)")D"
        $Current['durationUntilExternalUserDeletedAfterBlocked'] = "$($Settings.durationUntilExternalUserDeletedAfterBlocked)"
    }

    @{
        Expected = [PSCustomObject]$Expected
        Current  = [PSCustomObject]$Current
    }
}
