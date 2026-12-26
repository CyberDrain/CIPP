function Get-CIPPBaselineAssignmentGroupState {
    <#
    .SYNOPSIS
        Resolves the groups a baseline assigns to and lists them next to the groups an object is assigned to.
    .DESCRIPTION
        Groups is a comma-separated list of group names or ids. Returns Expected and Current as "Name (id)" lists and
        GroupIds and GroupNames for the executor, NoDataReason and ConfigError when a group does not resolve to exactly
        one group, or nothing when Groups names no group. CacheOnly resolves from CIPP's synced groups alone.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        $TenantFilter,
        $Groups,
        $AssignedGroupIds,
        [switch]$CacheOnly
    )

    $Names = @(foreach ($Name in "$Groups".Split(',')) { if ($Name.Trim()) { $Name.Trim() } })
    if ($Names.Count -eq 0) { return }
    $Lookup = Resolve-CIPPBaselineDirectoryReference -TenantFilter $TenantFilter -Kind Group -Reference $Names -CacheOnly:$CacheOnly
    if ($Lookup.Reason) { return @{ NoDataReason = "Groups: $($Lookup.Reason)"; ConfigError = $Lookup.Failed.Count -eq 0 } }

    $Wanted = [System.Collections.Generic.SortedSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($Name in $Names) {
        $Found = @($Lookup.Matches[$Name])
        if ($Found.Count -gt 1) { return @{ NoDataReason = "Group '$Name' matches $($Found.Count) groups; use its ID instead."; ConfigError = $true } }
        $null = $Wanted.Add("$($Found[0].id)")
    }
    $Assigned = [System.Collections.Generic.SortedSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($Id in @($AssignedGroupIds)) { if ($Id) { $null = $Assigned.Add("$Id") } }

    @{
        Expected   = @(foreach ($Id in $Wanted) { '{0} ({1})' -f ($Lookup.ById[$Id].displayName ?? 'unknown group'), $Id }) -join ', '
        Current    = @(foreach ($Id in $Assigned) { '{0} ({1})' -f ($Lookup.ById[$Id].displayName ?? 'unknown group'), $Id }) -join ', '
        GroupIds   = @($Wanted)
        GroupNames = @(foreach ($Id in $Wanted) { $Lookup.ById[$Id].displayName })
    }
}
