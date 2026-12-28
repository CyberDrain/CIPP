function Get-CIPPBaselinePriorityAccountGroupState {
    <#
    .SYNOPSIS
        Prepare hook for PriorityAccountGroup: direct members of a named group that are not marked as priority accounts.
    .DESCRIPTION
        Reads only the cache: the group and its direct members from Groups, the mark from
        PersistedCapabilities (CapabilityVIP) on Mailboxes. Only membersToMark and overLimit can
        drift. Priority accounts outside the group and members that cannot be marked are copied to
        both sides, so they are shown and never changed.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param($Item, $TenantFilter)

    $GroupName = "$($Item.Variables.GroupName)".Trim()

    $Groups = @(Get-CIPPBaselineCacheRows -TenantFilter $TenantFilter -Type 'Groups' -Fields 'id', 'displayName', 'groupTypes')
    if ($Groups.Count -eq 0 -and -not (Test-CIPPBaselineCacheCollected -TenantFilter $TenantFilter -Type 'Groups')) {
        return @{ Current = $null; NoDataReason = 'the groups cache could not be collected for this tenant' }
    }
    $Named = @($Groups.Where({ "$($_.displayName)" -eq $GroupName }))
    if ($Named.Count -eq 0) {
        return @{ Current = $null; NoDataReason = "no group named '$GroupName' was in the last sync of this tenant"; ConfigError = $true }
    }
    if ($Named.Count -gt 1) {
        return @{ Current = $null; NoDataReason = "$($Named.Count) groups are named '$GroupName' in this tenant and the standard needs exactly one"; ConfigError = $true }
    }
    if ($Named[0].groupTypes -contains 'DynamicMembership') {
        return @{ Current = $null; NoDataReason = "'$GroupName' is a dynamic group, whose members CIPP does not collect; use a group with assigned members"; ConfigError = $true }
    }
    $Group = @(New-CIPPDbRequest -TenantFilter $TenantFilter -Type 'Groups' -Id $Named[0].id -Fields 'members.id', 'members.userPrincipalName', 'members.displayName', 'members.@odata.type')[0]
    if ($null -eq $Group.members) {
        return @{ Current = $null; NoDataReason = "the members of '$GroupName' have not been collected" }
    }

    $Mailboxes = @(Get-CIPPBaselineCacheRows -TenantFilter $TenantFilter -Type 'Mailboxes' -CollectorArgs @{ Types = 'None' } -Fields 'ExternalDirectoryObjectId', 'UPN', 'PersistedCapabilities')
    if ($Mailboxes.Count -eq 0) { return @{ Current = $null; NoDataReason = 'no mailboxes are cached for this tenant' } }

    $MailboxById = @{}
    $Marked = [System.Collections.Generic.List[object]]::new()
    foreach ($Mailbox in $Mailboxes) {
        if ($Mailbox.ExternalDirectoryObjectId) { $MailboxById["$($Mailbox.ExternalDirectoryObjectId)"] = $Mailbox }
        if ($Mailbox.PersistedCapabilities -contains 'CapabilityVIP') { $Marked.Add($Mailbox) }
    }

    $MemberIds = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    $Unmarked = [System.Collections.Generic.List[string]]::new()
    $NotIncluded = [System.Collections.Generic.List[string]]::new()
    foreach ($Member in $Group.members) {
        if ($Member.'@odata.type' -eq '#microsoft.graph.group') {
            $NotIncluded.Add("$($Member.displayName) (nested group, its members are not included)")
        } elseif ($Member.'@odata.type' -eq '#microsoft.graph.user') {
            $null = $MemberIds.Add("$($Member.id)")
            $Mailbox = $MailboxById["$($Member.id)"]
            if (-not $Mailbox) {
                $NotIncluded.Add("$($Member.userPrincipalName) (no mailbox)")
            } elseif ($Mailbox.PersistedCapabilities -notcontains 'CapabilityVIP') {
                $Unmarked.Add("$($Mailbox.UPN)")
            }
        }
    }
    $Others = [System.Collections.Generic.List[string]]::new()
    foreach ($Mailbox in $Marked) {
        if (-not $MemberIds.Contains("$($Mailbox.ExternalDirectoryObjectId)")) { $Others.Add("$($Mailbox.UPN)") }
    }
    $Unmarked.Sort([System.StringComparer]::OrdinalIgnoreCase)
    $Others.Sort([System.StringComparer]::OrdinalIgnoreCase)
    $NotIncluded.Sort([System.StringComparer]::OrdinalIgnoreCase)

    # Microsoft allows 250 priority accounts per organisation.
    $Fits = [Math]::Min([Math]::Max(0, 250 - $Marked.Count), $Unmarked.Count)
    $ToMark = $Unmarked.GetRange(0, $Fits).ToArray()

    @{
        Expected = [PSCustomObject]@{
            membersToMark         = @()
            overLimit             = @()
            otherPriorityAccounts = $Others.ToArray()
            notIncluded           = $NotIncluded.ToArray()
        }
        Current  = [PSCustomObject]@{
            membersToMark         = $ToMark
            overLimit             = $Unmarked.GetRange($Fits, $Unmarked.Count - $Fits).ToArray()
            otherPriorityAccounts = $Others.ToArray()
            notIncluded           = $NotIncluded.ToArray()
            targets               = @(foreach ($Upn in $ToMark) { [PSCustomObject]@{ id = $Upn } })
        }
    }
}
