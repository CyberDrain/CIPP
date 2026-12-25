function Get-CIPPBaselineCrossTenantDefaultAccessState {
    <#
    .SYNOPSIS
        Prepare hook for CrossTenantDefaultAccess: the default cross-tenant access settings.
    .DESCRIPTION
        Grades only the configured settings of the default policy in the CrossTenantAccessPolicy
        cache. A setting reads as allowed or blocked only when users and applications share one
        access type and target all users and all applications; anything targeted reads as custom,
        so a block on one group never grades as a blanket block.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        $Item,
        $TenantFilter
    )

    $V = $Item.Variables
    $Expected = [ordered]@{}
    foreach ($Setting in 'b2bCollaborationInbound', 'b2bCollaborationOutbound', 'b2bDirectConnectInbound', 'b2bDirectConnectOutbound', 'tenantRestrictions') {
        $Want = "$($V.$Setting.value ?? $V.$Setting)"
        if ($Want) { $Expected[$Setting] = $Want }
    }
    if ($Expected.Count -eq 0) {
        return @{ Current = $null; NoDataReason = 'no settings are configured on this standard, so there is nothing to grade'; ConfigError = $true }
    }

    $Policy = @(Get-CIPPBaselineCacheRows -TenantFilter $TenantFilter -Type 'CrossTenantAccessPolicy')[0]
    if (-not $Policy) { return @{ Current = $null } }

    $Current = [ordered]@{}
    foreach ($Setting in $Expected.Keys) {
        $Users = $Policy.$Setting.usersAndGroups
        $Apps = $Policy.$Setting.applications
        $Current[$Setting] = if ($Users.accessType -eq $Apps.accessType -and
            @($Users.targets).Count -eq 1 -and "$(@($Users.targets)[0].target)" -eq 'AllUsers' -and
            @($Apps.targets).Count -eq 1 -and "$(@($Apps.targets)[0].target)" -eq 'AllApplications') {
            "$($Users.accessType)"
        } else { 'custom' }
    }

    @{
        Expected = [PSCustomObject]$Expected
        Current  = [PSCustomObject]$Current
    }
}
