function Get-CIPPBaselineAudienceTemplateState {
    <#
    .SYNOPSIS
        AudienceTemplate prepare hook: an audience's members, name and description against the group it manages.
    .DESCRIPTION
        The managed group is the one recorded for the audience in the AudienceTargets table (Get-CIPPAudienceTarget),
        found by id, so renaming the group or editing its description does not lose it.

        With no recorded group, or a recorded group that was deleted (only when re-creating missing groups is on), the
        audience's name decides, looked up in the cache and then live: no group with the name means the group is
        created; exactly one is adopted when adopting existing groups is on and refused otherwise; more than one is
        always refused. Re-creating therefore never adds a second group with the same name. Both switches come from the
        audience and can be overridden per baseline ('audience', 'yes' or 'no').

        Grades whether the group exists and is recorded, its name and description against the audience's, and who
        would join and leave (the first 100 names of each, then a count: UPNs for users); carries the member list and
        the group for the executor. The audience has a rules section per member type (users, devices, groups): the
        group's members are the union, and only members of the types it has rules for are managed. A groups section
        never adds the group itself or a group that contains it, and a mail-enabled group only takes users with a mail
        address. Also
        refused, with the reason: a missing audience or one that cannot be evaluated (licence, cache, rule); a synced,
        role-assignable or Microsoft 365 group, or one of the other kind; a managed group that became dynamic; a rename
        to a name another group has; and a change that would empty the group or remove more than a fifth of its members
        and more than five. Refusals about settings or data carry ConfigError; an unexpected failure does not, so the
        engine collects again and retries once.

        Members come from the Groups cache, which the engine refreshes after every run that changed the group; nothing
        is read live, so members of a group created since the cache was collected are not known until it is collected again. The change limits are the audience's: when maxRemovalPercent is set (no limit by default), a run
        that would remove more than that share of the members, and more than 5, changes nothing and reports why. allowEmptyGroup (default on)
        lets a rule that matches nobody empty the group.

        alwaysInclude adds users whatever the rules say (a UPN, or a display name one member user has). Owners come
        from ownerList (the same kind of names) and ownerRules (a users rule); when the audience sets either, owners
        who would join and leave are graded too, and owners are only removed when members are and at least one owner
        remains.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        $Item,
        $TenantFilter
    )
    # ConfigError: a re-collected Users cache cannot resolve these, and without it the engine re-collects Users and
    # evaluates the audience a second time.
    $Reference = "$($Item.Variables.audienceTemplate.value ?? $Item.Variables.audienceTemplate)"
    if ([string]::IsNullOrWhiteSpace($Reference)) { return @{ Current = $null; NoDataReason = 'no audience is selected'; ConfigError = $true } }
    $Audiences = Get-CIPPAudienceTemplate -TenantFilter $TenantFilter
    $Audience = $Audiences[$Reference]
    if (-not $Audience) { return @{ Current = $null; NoDataReason = "audience $Reference no longer exists"; ConfigError = $true } }
    $Name = "$($Audience.name)".Trim()
    $Description = "$($Audience.description)"
    $MailEnabled = "$($Audience.groupType)" -eq 'mailEnabledSecurity'
    $Kind = $MailEnabled ? 'mail-enabled security' : 'security'
    $RoleAssignable = $Audience.roleAssignable -eq $true
    $Pins = @(foreach ($Pin in @($Audience.alwaysInclude)) { if ("$Pin".Trim()) { "$Pin".Trim() } })
    $OwnerList = @(foreach ($Pin in @($Audience.ownerList)) { if ("$Pin".Trim()) { "$Pin".Trim() } })
    $ManageOwners = $OwnerList.Count -gt 0 -or $null -ne $Audience.ownerRules
    $Types = @(foreach ($Type in 'users', 'devices', 'groups') { if ($null -ne $Audience.rules.$Type -or ($Type -eq 'users' -and $Pins.Count -gt 0)) { $Type } })
    if ($Types.Count -eq 0) { return @{ Current = $null; NoDataReason = "audience '$Name' has no rules"; ConfigError = $true } }
    $RemoveMembers = $Audience.removeMembers -ne $false
    $Adopt = switch ("$($Item.Variables.adoptExisting.value ?? $Item.Variables.adoptExisting)") { 'yes' { $true } 'no' { $false } default { $Audience.adoptExisting -eq $true } }
    $Recreate = switch ("$($Item.Variables.recreateIfMissing.value ?? $Item.Variables.recreateIfMissing)") { 'yes' { $true } 'no' { $false } default { $Audience.recreateIfMissing -ne $false } }

    try {
        $Evaluations = @(foreach ($Type in $Types) {
                $Extra = if ($Type -eq 'users') { @{ AlwaysInclude = $Pins } } else { @{} }
                Invoke-CIPPAudienceEvaluation -TenantFilter $TenantFilter -Rule $Audience.rules.$Type -Audiences $Audiences -AudienceId $Reference -ObjectType $Type @Extra
            })
        $Owners = if ($ManageOwners) { Invoke-CIPPAudienceEvaluation -TenantFilter $TenantFilter -Rule $Audience.ownerRules -AlwaysInclude $OwnerList -Audiences $Audiences -AudienceId $Reference -ObjectType 'users' }
    } catch {
        $Settings = $_.Exception -is [System.ArgumentException] -or $_.Exception -is [System.Management.Automation.ItemNotFoundException]
        $Failure = $_.Exception.Message
        # The licences the rules need, one capability group each, so the engine reports a tenant without one as
        # unlicensed rather than as an error. An invalid rule has none to give and is reported as it is.
        $RequiredCapabilities = [System.Collections.Generic.List[object]]::new()
        try {
            $Presets = [System.Collections.Generic.HashSet[string]]::new()
            foreach ($Type in $Types) {
                $Extra = if ($Type -eq 'users') { @{ AlwaysInclude = $Pins } } else { @{} }
                foreach ($Preset in Invoke-CIPPAudienceEvaluation -Rule $Audience.rules.$Type -Audiences $Audiences -AudienceId $Reference -ObjectType $Type -ValidateOnly @Extra) { $null = $Presets.Add($Preset) }
            }
            if ($ManageOwners) { foreach ($Preset in Invoke-CIPPAudienceEvaluation -Rule $Audience.ownerRules -AlwaysInclude $OwnerList -Audiences $Audiences -AudienceId $Reference -ObjectType 'users' -ValidateOnly) { $null = $Presets.Add($Preset) } }
            foreach ($Preset in $Presets) { $RequiredCapabilities.Add(@(Test-CIPPStandardLicense -StandardName 'AudienceTemplate' -TenantFilter $TenantFilter -Preset $Preset -ListCapabilities)) }
        } catch {
            Write-Information "Audience '$Name' licences could not be listed: $($_.Exception.Message)"
        }
        return @{ Current = $null; NoDataReason = "audience '$Name' could not be evaluated: $Failure"; ConfigError = $Settings; RequiredCapabilities = $RequiredCapabilities }
    }

    # One resolver call answers both questions: the recorded group by id (a 404 is missing, any other failure is
    # reported) and the groups with the audience's name. ById also holds every cached group.
    $Stored = @(Get-CIPPAudienceTarget -TenantFilter $TenantFilter -AudienceId $Reference)[0]
    $StoredId = "$($Stored.GroupId)"
    $Fields = 'description', 'groupTypes', 'mailEnabled', 'securityEnabled', 'onPremisesSyncEnabled', 'isAssignableToRole'
    $Lookup = Resolve-CIPPBaselineDirectoryReference -TenantFilter $TenantFilter -Kind Group -Reference @($Name; if ($StoredId) { $StoredId }) -Fields $Fields
    if ($Lookup.Failed.Count -gt 0) {
        return @{ Current = $null; NoDataReason = "could not look up the groups of audience '$Name': $(@($Lookup.Failed.Values)[0])" }
    }
    if ($Lookup.ById.PSBase.Count -eq 0 -and -not (Test-CIPPBaselineCacheCollected -TenantFilter $TenantFilter -Type 'Groups')) {
        return @{ Current = $null; NoDataReason = 'the groups cache could not be collected for this tenant'; ConfigError = $true }
    }

    $Target = $null
    $Adopting = $false
    if ($StoredId) {
        $Target = @($Lookup.Matches[$StoredId])[0]
        if (-not $Target -and -not $Recreate) {
            return @{ Current = $null; NoDataReason = "the group audience '$Name' managed ($StoredId) no longer exists; turn on re-creating missing groups to create it again"; ConfigError = $true }
        }
    }
    $Named = @($Lookup.Matches[$Name])
    if (-not $Target) {
        if ($Named.Count -gt 1) { return @{ Current = $null; NoDataReason = "$($Named.Count) groups are named '$Name'; an audience only adopts a group when exactly one has its name, and never creates another"; ConfigError = $true } }
        if ($Named.Count -eq 1) {
            if (-not $Adopt) { return @{ Current = $null; NoDataReason = "a group named '$Name' already exists and is not managed by the audience; turn on adopting existing groups to take it over"; ConfigError = $true } }
            $Target = $Named[0]
            $Adopting = $true
        }
    } elseif ("$($Target.displayName)" -cne $Name -and @($Named.Where({ "$($_.id)" -ne "$($Target.id)" })).Count -gt 0) {
        return @{ Current = $null; NoDataReason = "another group is already named '$Name', so the group of audience '$Name' ('$($Target.displayName)') is not renamed to it; rename one of them"; ConfigError = $true }
    }
    if ($Target) {
        $Problem = if ($Target.onPremisesSyncEnabled -eq $true) { 'is synced from on-premises' }
        elseif (($Target.isAssignableToRole -eq $true) -ne $RoleAssignable) { $RoleAssignable ? 'is not role-assignable' : 'is role-assignable' }
        elseif (@($Target.groupTypes) -contains 'Unified') { 'is a Microsoft 365 group' }
        elseif ($Target.securityEnabled -ne $true) { 'is not a security group' }
        elseif (($Target.mailEnabled -eq $true) -ne $MailEnabled) { "is not a $Kind group" }
        elseif (-not $Adopting -and @($Target.groupTypes) -contains 'DynamicMembership') { 'has become dynamic' }
        if ($Problem) { return @{ Current = $null; NoDataReason = "group '$($Target.displayName)' $Problem, so audience '$Name' cannot manage its members"; ConfigError = $true } }
    }

    # A mail-enabled group's members are Exchange recipients: users without a mail address are left out and counted.
    $MemberIds = [System.Collections.Generic.List[string]]::new()
    $MemberNames = [System.Collections.Generic.List[string]]::new()
    $Addresses = @{}
    $NoMail = 0
    # A groups section never adds the audience's group, or a group that holds it (directly or nested): that would loop.
    $Containing = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    if ($Target -and $Types -contains 'groups') {
        $null = $Containing.Add("$($Target.id)")
        $Parents = @{}
        foreach ($Row in New-CIPPDbRequest -TenantFilter $TenantFilter -Type 'Groups' -Fields 'id', 'members.id' -AsDictionary) {
            foreach ($Member in @($Row.members)) {
                if (-not $Member.id) { continue }
                $List = $Parents["$($Member.id)"]
                if ($null -eq $List) { $List = [System.Collections.Generic.List[string]]::new(); $Parents["$($Member.id)"] = $List }
                $List.Add("$($Row.id)")
            }
        }
        $Queue = [System.Collections.Generic.Queue[string]]::new()
        $Queue.Enqueue("$($Target.id)")
        while ($Queue.Count -gt 0) {
            foreach ($ParentId in @($Parents[$Queue.Dequeue()])) { if ($ParentId -and $Containing.Add($ParentId)) { $Queue.Enqueue($ParentId) } }
        }
    }
    foreach ($Evaluation in $Evaluations) {
        for ($i = 0; $i -lt $Evaluation.MemberIds.Length; $i++) {
            if ($Containing.Contains($Evaluation.MemberIds[$i])) { continue }
            $Mail = "$($Evaluation.MemberMails[$i])"
            if ($MailEnabled -and -not $Mail) { $NoMail++; continue }
            $MemberIds.Add($Evaluation.MemberIds[$i])
            $MemberNames.Add($Evaluation.MemberNames[$i])
            if ($MailEnabled) { $Addresses[$Evaluation.MemberIds[$i]] = $Mail }
        }
    }

    # Current members of the group of the types the audience has rules for, and their names (UPN for users) for the
    # drift view.
    $Present = @{}
    $PresentOwners = @{}
    if ($Target) {
        $MemberTypes = @(foreach ($Type in $Types) { "#microsoft.graph.$($Type.TrimEnd('s'))" })
        foreach ($Row in New-CIPPDbRequest -TenantFilter $TenantFilter -Type 'Groups' -Id $Target.id -Fields 'id', 'members.id', 'members.userPrincipalName', 'members.displayName', 'members.@odata.type', 'owners.id', 'owners.userPrincipalName' -AsDictionary) {
            foreach ($Member in @($Row.members)) {
                $MemberType = "$($Member.'@odata.type')"
                if ($Member.id -and $MemberType -in $MemberTypes) { $Present[[string]$Member.id] = "$(($MemberType -eq '#microsoft.graph.user') ? $Member.userPrincipalName : $Member.displayName)" }
            }
            foreach ($Owner in @($Row.owners)) { if ($Owner.id) { $PresentOwners[[string]$Owner.id] = "$($Owner.userPrincipalName)" } }
        }
    }
    $OwnerUpns = @{}
    $OwnersJoining = [System.Collections.Generic.List[string]]::new()
    $OwnersLeaving = [System.Collections.Generic.List[string]]::new()
    if ($ManageOwners) {
        # Graph allows 100 owners: the first 100 matched, and with removals off the owners kept take slots too.
        $Room = $RemoveMembers ? 100 : 100 - $PresentOwners.Count
        for ($i = 0; $i -lt $Owners.MemberIds.Length; $i++) {
            $Id = $Owners.MemberIds[$i]
            $IsOwner = $PresentOwners.ContainsKey($Id)
            if ($RemoveMembers -or -not $IsOwner) {
                if ($Room -le 0) { continue }
                $Room--
            }
            $OwnerUpns[$Id] = $Owners.MemberNames[$i]
            if (-not $IsOwner) { $OwnersJoining.Add($Owners.MemberNames[$i]) }
        }
        # Never all of them: with no owner wanted, the group keeps the owners it has.
        if ($RemoveMembers -and $OwnerUpns.Count -gt 0) { foreach ($Id in $PresentOwners.PSBase.Keys) { if (-not $OwnerUpns.ContainsKey($Id)) { $OwnersLeaving.Add($PresentOwners[$Id]) } } }
    }
    $Wanted = [System.Collections.Generic.HashSet[string]]::new([string[]]$MemberIds, [StringComparer]::OrdinalIgnoreCase)
    $Joining = [System.Collections.Generic.List[string]]::new()
    for ($i = 0; $i -lt $MemberIds.Count; $i++) {
        if (-not $Present.ContainsKey($MemberIds[$i])) { $Joining.Add($MemberNames[$i]) }
    }
    $Leaving = [System.Collections.Generic.List[string]]::new()
    # With removing turned off the group only gains members, so the removal limits do not apply.
    if ($RemoveMembers) { foreach ($Id in $Present.PSBase.Keys) { if (-not $Wanted.Contains($Id)) { $Leaving.Add($Present[$Id]) } } }

    if ($RemoveMembers -and $Present.PSBase.Count -gt 0 -and $Wanted.Count -eq 0 -and $Audience.allowEmptyGroup -eq $false) {
        return @{ Current = $null; NoDataReason = "audience '$Name' matches nobody, and its settings do not allow emptying group '$($Target.displayName)'"; ConfigError = $true }
    }
    $Percent = $null -ne $Audience.maxRemovalPercent ? [double]$Audience.maxRemovalPercent : 100
    if ($Percent -lt 100 -and $Leaving.Count -gt [Math]::Max(5, [Math]::Floor($Present.PSBase.Count * $Percent / 100))) {
        return @{ Current = $null; NoDataReason = "audience '$Name' would remove $($Leaving.Count) of the $($Present.PSBase.Count) members of '$($Target.displayName)', more than its limit of $Percent% in one run; check the rule, or raise or turn off the limit"; ConfigError = $true }
    }

    $Expected = [PSCustomObject]@{ groupExists = $true; managed = $true; displayName = $Name; joining = @(); leaving = @() }
    $Current = [PSCustomObject]@{
        groupExists = $null -ne $Target
        managed     = $null -ne $Target -and -not $Adopting
        displayName = if ($Target) { "$($Target.displayName)" } else { $null }
        joining     = @($Joining.GetRange(0, [Math]::Min(100, $Joining.Count)); if ($Joining.Count -gt 100) { "...and $($Joining.Count - 100) more" })
        leaving     = @($Leaving.GetRange(0, [Math]::Min(100, $Leaving.Count)); if ($Leaving.Count -gt 100) { "...and $($Leaving.Count - 100) more" })
    }
    if ($ManageOwners) {
        $Expected | Add-Member -NotePropertyMembers @{ ownersJoining = @(); ownersLeaving = @() }
        $Current | Add-Member -NotePropertyMembers @{ ownersJoining = @($OwnersJoining); ownersLeaving = @($OwnersLeaving) }
    }
    # The description is only graded when the audience sets one.
    if ($Description) {
        $Expected | Add-Member -NotePropertyName 'description' -NotePropertyValue $Description
        $Current | Add-Member -NotePropertyName 'description' -NotePropertyValue $(if ($Target) { "$($Target.description)" })
    }
    # Carried for the executor, not graded.
    $Current | Add-Member -NotePropertyMembers @{
        audienceId     = $Reference
        groupId        = $Target.id
        staleGroupId   = if ($StoredId -and -not $Target) { $StoredId }
        groupName      = $Name
        newDescription = $Description
        mailEnabled    = $MailEnabled
        roleAssignable = $RoleAssignable
        removeMembers  = $RemoveMembers
        record         = -not $Target -or $Adopting -or $StoredId -ne "$($Target.id)"
        rename         = $null -ne $Target -and "$($Target.displayName)" -cne $Name
        describe       = $null -ne $Target -and $Description -and "$($Target.description)" -cne $Description
        dynamic        = $Adopting -and @($Target.groupTypes) -contains 'DynamicMembership'
        groupTypes     = @(@($Target.groupTypes).Where({ $_ -and $_ -ne 'DynamicMembership' }))
        memberIds      = [string[]]$MemberIds
        addresses      = $Addresses
        noMail         = $NoMail
        present        = $Present
        ownerIds       = [string[]]@($OwnerUpns.Keys)
        ownerUpns      = $OwnerUpns
        presentOwners  = $PresentOwners
    }
    @{
        Expected      = $Expected
        Current       = $Current
        # An empty list here means "nobody joins or leaves", not "no opinion".
        StrictCompare = @('joining', 'leaving'; if ($ManageOwners) { 'ownersJoining', 'ownersLeaving' })
    }
}
