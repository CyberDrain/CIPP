function Test-CIPPBaselineDefenderAssignment {
    <#
    .SYNOPSIS
        Whether a cached Defender policy is assigned to the target its baseline names.
    .DESCRIPTION
        Returns nothing when the baseline names no target ('Do not assign' or blank): the
        assignment then belongs to the technician and is not graded.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        $Policy,
        $AssignTo,
        [string]$TenantFilter
    )

    $Target = Get-CIPPIntuneAssignTarget -AssignTo $AssignTo
    if (-not $Target.Managed) { return }
    $Assignments = @($Policy.assignments)
    # No group belongs on these targets, and the compare reads the tenant's groups to name any it finds.
    if ($Assignments.Where({ $_.target.groupId })) { return $false }
    $Result = Compare-CIPPIntuneAssignments -ExistingAssignments $Assignments -ExpectedAssignTo $Target.AssignTo -PolicyType 'Catalog' -TenantFilter $TenantFilter
    # Unknown is not drift, as in the Intune Template baseline.
    $Result.Unknown -or [bool]$Result.Matched
}
