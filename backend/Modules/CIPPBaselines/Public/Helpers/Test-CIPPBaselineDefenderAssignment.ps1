function Test-CIPPBaselineDefenderAssignment {
    <#
    .SYNOPSIS
        Whether a cached Defender policy is assigned to the target its baseline names.
    .DESCRIPTION
        Returns nothing when the baseline names no target ('Do not assign' or blank): the
        assignment then belongs to the technician and is not graded. Otherwise returns IsAssigned.
        With a custom or excluded group the assignments must be exactly the broad targets and groups
        named, with no filter. The groups come from CIPP's synced groups only: Groups carries their
        ids and names for the write, or NoDataReason says why they cannot be checked.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        $Policy,
        $Variables,
        [string]$TenantFilter
    )

    $Target = Get-CIPPIntuneAssignTarget -AssignTo $Variables.AssignTo
    if (-not $Target.Managed) { return }
    $Assignments = @($Policy.assignments)
    $CustomGroup = $Target.AssignTo -eq 'customGroup'
    if (-not $CustomGroup -and [string]::IsNullOrWhiteSpace("$($Variables.excludeGroup)")) {
        # No group belongs on these targets, and the compare reads the tenant's groups to name any it finds.
        if ($Assignments.Where({ $_.target.groupId })) { return @{ IsAssigned = $false } }
        $Result = Compare-CIPPIntuneAssignments -ExistingAssignments $Assignments -ExpectedAssignTo $Target.AssignTo -PolicyType 'Catalog' -TenantFilter $TenantFilter
        # Unknown is not drift, as in the Intune Template baseline.
        return @{ IsAssigned = $Result.Unknown -or [bool]$Result.Matched }
    }

    $Include = if ($CustomGroup) { Get-CIPPBaselineAssignmentGroupState -TenantFilter $TenantFilter -Groups $Variables.customGroup -CacheOnly }
    if ($CustomGroup -and -not $Include) { return @{ NoDataReason = 'Custom group is chosen but no group name is entered.'; ConfigError = $true } }
    if ($Include.NoDataReason) { return @{ NoDataReason = $Include.NoDataReason; ConfigError = $Include.ConfigError } }
    $Exclude = Get-CIPPBaselineAssignmentGroupState -TenantFilter $TenantFilter -Groups $Variables.excludeGroup -CacheOnly
    if ($Exclude.NoDataReason) { return @{ NoDataReason = $Exclude.NoDataReason; ConfigError = $Exclude.ConfigError } }
    # Microsoft refuses this, but only after a missing policy has been created.
    $Both = @(for ($Index = 0; $Index -lt $Exclude.GroupIds.Count; $Index++) { if ($Exclude.GroupIds[$Index] -in $Include.GroupIds) { $Exclude.GroupNames[$Index] } })
    if ($Both.Count) { return @{ NoDataReason = "The same group is both chosen and excluded: $($Both -join ', '). Remove it from one of the two."; ConfigError = $true } }

    $Wanted = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($Broad in (Get-CIPPIntuneAssignmentTarget -AssignTo $Target.AssignTo -PolicyType 'configurationPolicies').Targets) { $null = $Wanted.Add("$($Broad.'@odata.type')|") }
    foreach ($Id in $Include.GroupIds) { $null = $Wanted.Add("#microsoft.graph.groupAssignmentTarget|$Id") }
    foreach ($Id in $Exclude.GroupIds) { $null = $Wanted.Add("#microsoft.graph.exclusionGroupAssignmentTarget|$Id") }
    $Assigned = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    $Filtered = $false
    foreach ($Assignment in $Assignments) {
        if (-not $Assignment.target) { continue }
        $null = $Assigned.Add("$($Assignment.target.'@odata.type')|$($Assignment.target.groupId)")
        # Graph returns the empty GUID on some assignments that have no filter.
        $FilterId = "$($Assignment.target.deviceAndAppManagementAssignmentFilterId)"
        if ($FilterId -and $FilterId -ne '00000000-0000-0000-0000-000000000000') { $Filtered = $true }
    }

    @{
        IsAssigned = -not $Filtered -and $Assigned.SetEquals($Wanted)
        Groups     = @{
            GroupName         = $Target.AssignTo
            GroupIds          = @(if ($Include) { $Include.GroupIds })
            GroupNames        = @(if ($Include) { $Include.GroupNames })
            ExcludeGroupIds   = @(if ($Exclude) { $Exclude.GroupIds })
            ExcludeGroupNames = @(if ($Exclude) { $Exclude.GroupNames })
        }
    }
}
