function Invoke-CIPPAudienceEvaluation {
    <#
    .SYNOPSIS
        Evaluates an audience rules section against a tenant's cache and returns the users, devices or groups it matches.
    .DESCRIPTION
        A rule is a group: @{ match = 'all' | 'any'; conditions = @(...) }.
        A condition is a nested group or a property condition @{ property; operator; value }. Nothing is negated: every
        operator has an opposite. A groupMember value is a group id, a group display name or 'audience:<guid>' for
        another audience's members.

        Properties come from a fixed catalog, each mapped to a cache type and field. Only the fields a rule uses are
        read, each cache once. Evaluation is set-based: a condition becomes the set of user ids it matches and groups
        intersect or union those sets.

        A user with no row in a joined cache reads the property's Missing value (not MFA registered, risk level none);
        otherwise a missing value matches no comparison, so a user who never signed in is not "older than" any date.
        Admin roles include roles held through role-assignable groups. Properties whose data needs a licence
        (sign-in and MFA registration need Entra ID P1, risk needs P2, eligible roles PIM, devices Intune, mailboxes
        Exchange) are refused for a tenant without it, and a property whose missing value would mean something
        (not MFA registered) refuses to run when the cache holds no value for anyone.

        Tenant tokens (%variable%) must already be resolved. Referenced audiences come from -Audiences (GUID -> rule, or
        GUID -> template with .rules per member type, as Get-CIPPAudienceTemplate returns them: a reference reads the
        section of the same type, and none is an empty set);
        a circular reference throws. A cache a rule needs that was never collected throws ItemNotFoundException, so
        missing data never moves members; how fresh a cache is, the baseline engine decides. -ObjectType picks what
        the audience holds (users, devices or groups; properties apply to the types they list). Returns member ids, with
        their names (UPN for users, display name otherwise) and mail addresses at the same positions, in cache order.
        -Breakdown adds, for a preview: Total (objects evaluated), ConditionCounts (objects meeting each top-level
        condition) and Objects (up to 2,000 rows, members first: name, the object type's detail field, member, and the
        top-level conditions the object does not meet by position). With -Before (the ids the saved rules match) each
        row also carries before, rows that change come first, and BeforeCount, Joining and Leaving are added.
        -AlwaysInclude (users only) adds users whatever the rule says: a UPN, or a display name that exactly one
        member (not guest) user has; names that match nobody are skipped. With it the rule can be left out, and
        pinned rows carry pinned. -ValidateOnly checks the rule (and the audiences it uses)
        without a tenant and returns the licence presets its properties need; -AudienceId names the audience being saved, so a rule that leads back to it through other
        audiences is refused.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        [string]$TenantFilter,
        $Rule,
        # Users added whatever the rule says: UPNs, or display names one member user has
        [string[]]$AlwaysInclude,
        [hashtable]$Audiences = @{},
        # What the audience holds: users (default), devices or groups
        [string]$ObjectType = 'users',
        [switch]$Breakdown,
        # With -Breakdown: the ids the saved rules match, to mark each row's before state and list changes first
        [System.Collections.Generic.HashSet[string]]$Before,
        [string]$AudienceId,
        [switch]$ValidateOnly
    )

    $Definitions = Get-CIPPAudiencePropertyCatalog
    if (-not $Definitions.ObjectTypes.Contains($ObjectType)) { throw [System.ArgumentException]::new("An audience holds users, devices or groups, not '$ObjectType'.") }
    $Type = $Definitions.ObjectTypes[$ObjectType]
    $Primary = $Type.Source
    $Sources = $Definitions.Sources
    $Catalog = $Definitions.Catalog
    $Operators = $Definitions.Operators
    $LicenceNames = $Definitions.LicenceNames
    $AlwaysInclude = @(foreach ($Pin in $AlwaysInclude) { if ("$Pin".Trim()) { "$Pin".Trim() } })
    if ($AlwaysInclude.Count -gt 0 -and $ObjectType -ne 'users') { throw [System.ArgumentException]::new('Only users can be always included.') }
    if ($null -eq $Rule -and $AlwaysInclude.Count -eq 0) { throw [System.ArgumentException]::new('An audience section needs a rule or users to always include.') }

    # Validate the whole rule, referenced audiences included, and collect the fields each source needs.
    $Fields = @{ $Primary = [System.Collections.Generic.HashSet[string]]::new([string[]]$Type.Fields, [StringComparer]::OrdinalIgnoreCase) }
    if ($AlwaysInclude.Count -gt 0) { foreach ($Field in 'userPrincipalName', 'displayName', 'userType') { $null = $Fields[$Primary].Add($Field) } }
    $Licences = @{}
    $Seen = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $Stack = [System.Collections.Generic.Stack[object]]::new()
    if ($null -ne $Rule) { $Stack.Push($Rule) }
    while ($Stack.Count -gt 0) {
        $Node = $Stack.Pop()
        if ($Node.negate -eq $true) { throw [System.ArgumentException]::new('Rules cannot be negated: use the opposite operator (such as ne, notIn, notContains or containsNone) instead.') }
        if ($null -ne $Node.conditions) {
            if (@($Node.conditions).Count -eq 0) { throw [System.ArgumentException]::new('A rule group needs at least one condition.') }
            if ($Node.match -and $Node.match -notin 'all', 'any') { throw [System.ArgumentException]::new("Rule groups match 'all' or 'any', not '$($Node.match)'.") }
            foreach ($Child in @($Node.conditions)) {
                if ($Child.audience) { throw [System.ArgumentException]::new("Use 'Member of group' with the audience as a value to depend on another audience.") }
                $Stack.Push($Child)
            }
            if (@($Node.exclude).Where({ $_ }).Count -gt 0) { throw [System.ArgumentException]::new("Rules no longer leave out audiences: add a 'Member of group' condition with 'is not a member of' the audience instead.") }
        } elseif ($Node.audience) {
            if ($AudienceId -and "$($Node.audience)" -eq $AudienceId) { throw [System.ArgumentException]::new('An audience cannot include itself, directly or through the audiences it uses.') }
            if (-not $Audiences.ContainsKey("$($Node.audience)")) { throw [System.Management.Automation.ItemNotFoundException]::new("Audience $($Node.audience) does not exist.") }
            # A saved audience contributes its section of the same type (none is an empty set); a bare rule is used as is.
            $Ref = $Audiences["$($Node.audience)"]
            $RefRule = if ($null -ne $Ref.rules) { $Ref.rules.$ObjectType } else { $Ref }
            if ($null -ne $RefRule -and $Seen.Add("$($Node.audience)")) { $Stack.Push($RefRule) }
        } elseif ($Node.property) {
            $Def = $Catalog["$($Node.property)"]
            if (-not $Def) { throw [System.ArgumentException]::new("'$($Node.property)' is not a supported audience property.") }
            if ($Def.ObjectTypes -notcontains $ObjectType) { throw [System.ArgumentException]::new("'$($Node.property)' does not apply to $ObjectType.") }
            if ("$($Node.operator)" -in 'ownerOf', 'notOwnerOf' -and $ObjectType -ne 'users') { throw [System.ArgumentException]::new('Only users own groups: an owner condition belongs in the users rules.') }
            $Op = "$($Node.operator)"
            if ($Op -notin $Operators[$Def.Kind]) { throw [System.ArgumentException]::new("'$Op' cannot be used with '$($Node.property)'. Use one of: $($Operators[$Def.Kind] -join ', ').") }
            # Read values exactly as Resolve-CIPPAudienceNode does: picker options carry the id in .value.
            $Values = @(foreach ($Item in @($Node.value)) { if ($null -ne $Item -and "$($Item.value ?? $Item)" -ne '') { "$($Item.value ?? $Item)" } })
            if ($Op -notin 'exists', 'notExists', 'isEmpty', 'notEmpty' -and $Values.Count -eq 0) { throw [System.ArgumentException]::new("'$($Node.property)' $Op needs a value.") }
            # A tenant variable is filled in per tenant, so its format is checked when the audience is evaluated.
            $Variable = $ValidateOnly -and "$($Values[0])".Contains('%')
            if ($Def.Kind -eq 'bool' -and -not $Variable -and $Values[0] -notin 'true', 'false') { throw [System.ArgumentException]::new("'$($Node.property)' is true or false, not '$($Values[0])'.") }
            if ($Op -in 'olderThan', 'newerThan' -and -not $Variable) {
                $Span = try { [System.Xml.XmlConvert]::ToTimeSpan($Values[0]) } catch { $null }
                $Cutoff = if ($null -ne $Span -and $Span -gt [TimeSpan]::Zero) { try { [datetime]::UtcNow.Subtract($Span) } catch { $null } }
                if ($null -eq $Cutoff) { throw [System.ArgumentException]::new("'$($Values[0])' is not a positive duration such as P90D.") }
            }
            if ($Def.Kind -ne 'group') {
                if (-not $Fields[$Def.Source]) { $Fields[$Def.Source] = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase) }
                $null = $Fields[$Def.Source].Add($Def.Path)
                $null = $Fields[$Def.Source].Add($Sources[$Def.Source].Key)
                if ($Sources[$Def.Source].PrimaryKey) { $null = $Fields[$Primary].Add($Sources[$Def.Source].PrimaryKey) }
                if ($Sources[$Def.Source].Newest) { $null = $Fields[$Def.Source].Add($Sources[$Def.Source].Newest) }
            }
            # A group condition naming only audiences needs no Groups cache.
            $NamesGroup = $Def.Kind -eq 'group' -and @($Values).Where({ -not $_.StartsWith('audience:', [StringComparison]::OrdinalIgnoreCase) }, 'First').Count -gt 0
            if ($NamesGroup -or $Sources[$Def.Source].ExpandGroups) {
                if (-not $Fields.Groups) { $Fields.Groups = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase) }
                foreach ($Field in 'id', 'displayName', 'members.id', 'groupTypes') { $null = $Fields.Groups.Add($Field) }
                if ($Op -in 'ownerOf', 'notOwnerOf') { $null = $Fields.Groups.Add('owners.id') }
            }
            if ($Def.Kind -eq 'group') {
                foreach ($Value in $Values) {
                    if (-not $Value.StartsWith('audience:', [StringComparison]::OrdinalIgnoreCase)) { continue }
                    if ($Op -in 'ownerOf', 'notOwnerOf') { throw [System.ArgumentException]::new('An audience has no owners: name groups for an owner condition.') }
                    $Stack.Push([PSCustomObject]@{ audience = $Value.Substring(9) })
                }
            }
            if ($Def.Licence -and -not $Licences.ContainsKey($Def.Licence)) { $Licences[$Def.Licence] = "$($Node.property)" }
        } else {
            throw [System.ArgumentException]::new('Every condition needs a property.')
        }
    }

    if ($ValidateOnly) { return [string[]]@($Licences.Keys) }
    if (-not $TenantFilter) { throw [System.ArgumentException]::new('A tenant is required to evaluate an audience.') }

    # Load each source once with only the fields collected above. A zero count means collected and empty: rows a
    # collector left behind when it last streamed nothing are not current, so they are not read.
    $Domain = @(Get-Tenants -TenantFilter $TenantFilter)[0].defaultDomainName
    if (-not $Domain) { throw [System.Management.Automation.ItemNotFoundException]::new("Tenant $TenantFilter was not found.") }
    # A failed capabilities lookup reads as unlicensed in Test-CIPPStandardLicense; report it as the failure it is.
    if ($Licences.Count -gt 0) {
        try { $null = Get-CIPPTenantCapabilities -TenantFilter $Domain } catch { throw "Could not check the licences of ${Domain}: $($_.Exception.Message)" }
    }
    foreach ($Licence in $Licences.Keys) {
        if (-not (Test-CIPPStandardLicense -StandardName 'Audiences' -TenantFilter $Domain -Preset $Licence -SkipLog)) {
            throw [System.ArgumentException]::new("'$($Licences[$Licence])' needs $($LicenceNames[$Licence]), and $Domain is not licensed for it.")
        }
    }
    $Data = @{}
    foreach ($Source in @($Fields.Keys)) {
        $CacheType = $Sources[$Source].Type ?? $Source
        $Count = @(Get-CIPPDbItem -Partition $Domain -Type $CacheType -CountsOnly)[0]
        if (-not $Count) { throw [System.Management.Automation.ItemNotFoundException]::new("The $CacheType cache has not been collected for $TenantFilter yet, or the tenant is not licensed for it.") }
        # Wrapped outside the if: an if used as a value unrolls a one-row array into the row itself.
        $Data[$Source] = @(if ([int]$Count.DataCount -gt 0) { New-CIPPDbRequest -TenantFilter $TenantFilter -Type $CacheType -Fields ([string[]]@($Fields[$Source])) -AsDictionary })
    }
    if ($Data[$Primary].Count -eq 0) { throw [System.Management.Automation.ItemNotFoundException]::new("CIPP has no $ObjectType collected for $TenantFilter.") }

    $Objects = $Data[$Primary]
    if ($ObjectType -eq 'groups') {
        $Objects = @(foreach ($Row in $Objects) { if ($Row.securityEnabled -eq $true -and $Row.mailEnabled -ne $true -and @($Row.groupTypes) -notcontains 'Unified') { $Row } })
    }
    $Ids = [string[]]::new($Objects.Count)
    for ($i = 0; $i -lt $Ids.Length; $i++) { $Ids[$i] = [string]$Objects[$i].id }
    $Universe = [System.Collections.Generic.HashSet[string]]::new($Ids, [StringComparer]::OrdinalIgnoreCase)
    $Context = @{
        TenantFilter  = $TenantFilter
        Primary       = $Primary
        ObjectType    = $ObjectType
        Objects       = $Objects
        Catalog       = $Catalog
        Sources       = $Sources
        Data          = $Data
        Ids           = $Ids
        Index         = @{}
        Universe      = $Universe
        Audiences     = $Audiences
        AudienceSets  = @{}
        Visiting      = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    }
    $Result = if ($null -ne $Rule) { Resolve-CIPPAudienceNode -Node $Rule -Context $Context } else { @{ Set = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase); Children = @() } }
    $Pinned = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    if ($AlwaysInclude.Count -gt 0) {
        # A display name only counts when one member user has it, so a guest named like a pinned account is never added.
        $ByUpn = @{}
        $ByName = @{}
        foreach ($Object in $Objects) {
            if ($Object.userPrincipalName) { $ByUpn["$($Object.userPrincipalName)"] = "$($Object.id)" }
            if ($Object.displayName -and $Object.userType -ne 'Guest') { $DisplayName = "$($Object.displayName)"; $ByName[$DisplayName] = $ByName.ContainsKey($DisplayName) ? '' : "$($Object.id)" }
        }
        foreach ($Pin in $AlwaysInclude) {
            $Id = $ByUpn[$Pin] ?? $ByName[$Pin]
            if ($Id) { $null = $Pinned.Add($Id); $null = $Result.Set.Add($Id) }
        }
    }

    $MemberIds = [string[]]@(for ($i = 0; $i -lt $Ids.Length; $i++) { if ($Result.Set.Contains($Ids[$i])) { $Ids[$i] } })
    $MemberNames = [string[]]@(for ($i = 0; $i -lt $Ids.Length; $i++) { if ($Result.Set.Contains($Ids[$i])) { "$($Objects[$i].($Type.Name))" } })
    $MemberMails = [string[]]@(for ($i = 0; $i -lt $Ids.Length; $i++) { if ($Result.Set.Contains($Ids[$i])) { "$($Objects[$i].mail)" } })
    $Output = [PSCustomObject]@{
        Count       = $MemberIds.Length
        MemberIds   = $MemberIds
        MemberNames = $MemberNames
        MemberMails = $MemberMails
    }
    if ($Breakdown) {
        $Children = @($Result.Children)
        $Rows = [System.Collections.Generic.List[object]]::new()
        # Up to 2,000 rows: with a before state, joining then leaving then staying then the rest; otherwise members
        # then the rest. Each pass is (member now, member before).
        $Passes = if ($null -ne $Before) { @(@($true, $false), @($false, $true), @($true, $true), @($false, $false)) } else { @(@($true, $null), @($false, $null)) }
        foreach ($Pass in $Passes) {
            for ($i = 0; $i -lt $Ids.Length -and $Rows.Count -lt 2000; $i++) {
                if ($Result.Set.Contains($Ids[$i]) -ne $Pass[0]) { continue }
                if ($null -ne $Before -and $Before.Contains($Ids[$i]) -ne $Pass[1]) { continue }
                $Row = [ordered]@{
                    displayName  = $Objects[$i].displayName
                    $Type.Detail = $Objects[$i].($Type.Detail)
                    member       = $Pass[0]
                    failed       = @(for ($c = 0; $c -lt $Children.Count; $c++) { if (-not $Children[$c].Contains($Ids[$i])) { $c } })
                }
                if ($Pinned.Contains($Ids[$i])) { $Row.pinned = $true }
                if ($null -ne $Before) { $Row.before = $Pass[1] }
                $Rows.Add([PSCustomObject]$Row)
            }
        }
        $Summary = [ordered]@{
            Total           = $Ids.Length
            ConditionCounts = @(foreach ($Child in $Children) { $Child.Count })
            Objects         = $Rows.ToArray()
        }
        if ($null -ne $Before) {
            $Joining = 0
            $Leaving = 0
            $Kept = 0
            for ($i = 0; $i -lt $Ids.Length; $i++) {
                $Now = $Result.Set.Contains($Ids[$i])
                $Was = $Before.Contains($Ids[$i])
                if ($Now -and -not $Was) { $Joining++ } elseif ($Was -and -not $Now) { $Leaving++ } elseif ($Now) { $Kept++ }
            }
            $Summary.BeforeCount = $Kept + $Leaving
            $Summary.Joining = $Joining
            $Summary.Leaving = $Leaving
        }
        $Output | Add-Member -NotePropertyMembers $Summary
    }
    $Output
}
