function Get-CIPPAudienceGroupMember {
    <#
    .SYNOPSIS
        Member ids of groups, following nested groups the Groups cache holds.
    .DESCRIPTION
        $Groups maps group id -> cached group row (id, members.id, groupTypes). Returns the ids of every member, nested
        groups included (their own members are followed too), so an audience of groups can match the groups inside one.
        -GroupsOnly is for a groups section: a dynamic group cannot hold groups, so it is not expanded (nor refused). Throws for a group the cache does not hold and for dynamic groups, whose members the
        Groups cache does not collect. Used by audience evaluation for group conditions and for admin roles held
        through role-assignable groups.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        [hashtable]$Groups,
        [string[]]$GroupIds,
        [string]$TenantFilter,
        [switch]$GroupsOnly
    )
    $Members = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $Visited = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $Queue = [System.Collections.Generic.Queue[string]]::new()
    foreach ($GroupId in $GroupIds) { if ($Visited.Add($GroupId)) { $Queue.Enqueue($GroupId) } }
    while ($Queue.Count -gt 0) {
        $GroupId = $Queue.Dequeue()
        $Group = $Groups[$GroupId]
        if (-not $Group) { throw [System.Management.Automation.ItemNotFoundException]::new("Group $GroupId is not in the Groups cache for $TenantFilter.") }
        if (@($Group.groupTypes) -contains 'DynamicMembership') {
            if ($GroupsOnly) { continue }
            throw [System.ArgumentException]::new("Group $GroupId is a dynamic group. CIPP does not cache dynamic group members; use an audience for that membership instead.")
        }
        foreach ($MemberId in @($Group.members.id)) {
            if (-not $MemberId) { continue }
            $null = $Members.Add($MemberId)
            if ($Groups.ContainsKey($MemberId) -and $Visited.Add($MemberId)) { $Queue.Enqueue($MemberId) }
        }
    }
    # The comma keeps the set whole instead of unrolling it into the pipeline.
    , $Members
}
