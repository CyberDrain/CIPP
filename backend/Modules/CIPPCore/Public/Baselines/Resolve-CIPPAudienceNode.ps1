function Resolve-CIPPAudienceNode {
    <#
    .SYNOPSIS
        Resolves one audience rule node to the set of object ids (users, devices or groups) it matches.
    .DESCRIPTION
        Recursive part of Invoke-CIPPAudienceEvaluation, which validates the rule, loads the caches and builds
        $Context first. Returns @{ Set; Children }: for a group node, the sets of its conditions, which the preview uses
        to say why a user is in or out.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        $Node,
        [hashtable]$Context
    )
    $Universe = $Context.Universe
    $Ids = $Context.Ids
    $Set = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $ChildSets = $null

    if ($null -ne $Node.conditions) {
        $Any = $Node.match -eq 'any'
        $Children = @(foreach ($Child in @($Node.conditions)) { Resolve-CIPPAudienceNode -Node $Child -Context $Context })
        $Set.UnionWith($Children[0].Set)
        for ($i = 1; $i -lt $Children.Count; $i++) {
            if ($Any) { $Set.UnionWith($Children[$i].Set) } else { $Set.IntersectWith($Children[$i].Set) }
        }
        $ChildSets = @(foreach ($C in $Children) { , $C.Set })
    } elseif ($Node.audience) {
        $Id = "$($Node.audience)"
        if (-not $Context.AudienceSets.ContainsKey($Id)) {
            if (-not $Context.Visiting.Add($Id)) { throw [System.ArgumentException]::new("Audience $Id refers back to itself through the audiences it uses.") }
            # A saved audience contributes its section of this type, and nothing when it has none.
            $Ref = $Context.Audiences[$Id]
            $RefRule = if ($null -ne $Ref.rules) { $Ref.rules.($Context.ObjectType) } else { $Ref }
            # Assigned in each branch: an if used as a value would unroll the set.
            if ($null -eq $RefRule) {
                $Context.AudienceSets[$Id] = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            } else {
                $Context.AudienceSets[$Id] = (Resolve-CIPPAudienceNode -Node $RefRule -Context $Context).Set
            }
            $null = $Context.Visiting.Remove($Id)
        }
        $Set.UnionWith($Context.AudienceSets[$Id])
    } else {
        $Def = $Context.Catalog["$($Node.property)"]
        $Op = "$($Node.operator)"
        # Option objects from a picker carry the id in .value.
        $Values = @(foreach ($Item in @($Node.value)) { if ($null -ne $Item -and "$($Item.value ?? $Item)" -ne '') { "$($Item.value ?? $Item)" } })
        $ValueSet = [System.Collections.Generic.HashSet[string]]::new([string[]]$Values, [StringComparer]::OrdinalIgnoreCase)
        $Text = "$($Values[0])"

        $Groups = $Context.Index['Groups']
        if ($null -eq $Groups -and $Context.Data.ContainsKey('Groups')) {
            $Groups = @{}
            foreach ($Group in $Context.Data.Groups) { $Groups["$($Group.id)"] = $Group }
            $Context.Index['Groups'] = $Groups
        }

        if ($Def.Kind -eq 'group') {
            # A value is a group id, a group display name, or 'audience:<guid>' for another audience's members.
            $GroupIds = [System.Collections.Generic.List[string]]::new()
            $AudienceIds = [System.Collections.Generic.List[string]]::new()
            foreach ($Value in $Values) {
                if ($Value.StartsWith('audience:', [StringComparison]::OrdinalIgnoreCase)) { $AudienceIds.Add($Value.Substring(9)); continue }
                $Parsed = [guid]::Empty
                if (($null -ne $Groups -and $Groups.ContainsKey($Value)) -or [guid]::TryParse($Value, [ref]$Parsed)) { $GroupIds.Add($Value); continue }
                $ByName = $Context.Index['GroupsByName']
                if ($null -eq $ByName) {
                    $ByName = [System.Collections.Generic.Dictionary[string, object]]::new([StringComparer]::OrdinalIgnoreCase)
                    foreach ($Group in $Context.Data.Groups) {
                        $Name = "$($Group.displayName)"
                        if (-not $Name) { continue }
                        $NameIds = $null
                        if (-not $ByName.TryGetValue($Name, [ref]$NameIds)) { $NameIds = [System.Collections.Generic.List[string]]::new(); $ByName[$Name] = $NameIds }
                        $NameIds.Add("$($Group.id)")
                    }
                    $Context.Index['GroupsByName'] = $ByName
                }
                $NameIds = $null
                if (-not $ByName.TryGetValue($Value, [ref]$NameIds)) { throw [System.Management.Automation.ItemNotFoundException]::new("No group named '$Value' is in the Groups cache for $($Context.TenantFilter).") }
                if ($NameIds.Count -gt 1) { throw [System.ArgumentException]::new("$($NameIds.Count) groups in $($Context.TenantFilter) are named '$Value'. Use the group's id instead.") }
                $GroupIds.Add($NameIds[0])
            }
            # in, notIn and inAll follow nested groups; directIn reads only a group's own members, ownerOf and notOwnerOf
            # its owners. An audience counts as one group of its members.
            $Members = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            if ($Op -in 'directIn', 'ownerOf', 'notOwnerOf') {
                $Field = ($Op -eq 'directIn') ? 'members' : 'owners'
                foreach ($GroupId in $GroupIds) {
                    $Group = $Groups[$GroupId]
                    if (-not $Group) { throw [System.Management.Automation.ItemNotFoundException]::new("Group $GroupId is not in the Groups cache for $($Context.TenantFilter).") }
                    if ($Op -eq 'directIn' -and $Context.ObjectType -ne 'groups' -and @($Group.groupTypes) -contains 'DynamicMembership') {
                        throw [System.ArgumentException]::new("Group $GroupId is a dynamic group. CIPP does not cache dynamic group members; use an audience for that membership instead.")
                    }
                    foreach ($Member in @($Group.$Field)) { if ($Member.id) { $null = $Members.Add("$($Member.id)") } }
                }
                foreach ($AudienceId in $AudienceIds) { $Members.UnionWith((Resolve-CIPPAudienceNode -Node ([PSCustomObject]@{ audience = $AudienceId }) -Context $Context).Set) }
            } elseif ($Op -eq 'inAll') {
                $Sets = @(
                    foreach ($GroupId in $GroupIds) { , (Get-CIPPAudienceGroupMember -Groups $Groups -GroupIds @($GroupId) -TenantFilter $Context.TenantFilter -GroupsOnly:($Context.ObjectType -eq 'groups')) }
                    foreach ($AudienceId in $AudienceIds) { , (Resolve-CIPPAudienceNode -Node ([PSCustomObject]@{ audience = $AudienceId }) -Context $Context).Set }
                )
                $Members.UnionWith($Sets[0])
                for ($s = 1; $s -lt $Sets.Count; $s++) { $Members.IntersectWith($Sets[$s]) }
            } else {
                $Members = Get-CIPPAudienceGroupMember -Groups $Groups -GroupIds $GroupIds -TenantFilter $Context.TenantFilter -GroupsOnly:($Context.ObjectType -eq 'groups')
                foreach ($AudienceId in $AudienceIds) { $Members.UnionWith((Resolve-CIPPAudienceNode -Node ([PSCustomObject]@{ audience = $AudienceId }) -Context $Context).Set) }
            }
            if ($Op -in 'notIn', 'notOwnerOf') {
                $Set.UnionWith($Universe)
                $Set.ExceptWith($Members)
            } else {
                $Set.UnionWith($Members)
                $Set.IntersectWith($Universe)
            }
        } else {
            $Source = $Context.Sources[$Def.Source]
            $Segments = $Def.Path.Split('.')
            $Lookup = $null
            $JoinIds = $Ids
            if ($Def.Source -ne $Context.Primary) {
                # Built once per source (per property for Many sources) and reused by every condition on it.
                $IndexKey = if ($Source.Many) { "$($Def.Source)|$($Def.Path)" } else { $Def.Source }
                $Lookup = $Context.Index[$IndexKey]
                if ($null -eq $Lookup) {
                    $Lookup = @{}
                    $KeySegments = $Source.Key.Split('.')
                    foreach ($Row in $Context.Data[$Def.Source]) {
                        $Keys = $Row
                        foreach ($Segment in $KeySegments) { if ($null -eq $Keys) { break }; $Keys = $Keys.$Segment }
                        if (-not $Source.Many) {
                            if (-not $Keys) { continue }
                            $Held = $Lookup["$Keys"]
                            if ($null -eq $Held -or ($Source.Newest -and ($Row.($Source.Newest) -as [datetime]) -gt ($Held.($Source.Newest) -as [datetime]))) { $Lookup["$Keys"] = $Row }
                            continue
                        }
                        $Value = $Row
                        foreach ($Segment in $Segments) { if ($null -eq $Value) { break }; $Value = $Value.$Segment }
                        foreach ($Key in $Keys) {
                            if (-not $Key) { continue }
                            $List = $Lookup["$Key"]
                            if ($null -eq $List) { $List = [System.Collections.Generic.List[object]]::new(); $Lookup["$Key"] = $List }
                            foreach ($Item in $Value) { $List.Add($Item) }
                        }
                    }
                    # Roles held through a role-assignable group belong to the group's members.
                    if ($Source.ExpandGroups -and $Groups) {
                        foreach ($Key in @($Lookup.Keys)) {
                            if (-not $Groups.ContainsKey($Key)) { continue }
                            foreach ($MemberId in (Get-CIPPAudienceGroupMember -Groups $Groups -GroupIds @($Key) -TenantFilter $Context.TenantFilter)) {
                                $List = $Lookup[$MemberId]
                                if ($null -eq $List) { $List = [System.Collections.Generic.List[object]]::new(); $Lookup[$MemberId] = $List }
                                $List.AddRange($Lookup[$Key])
                            }
                        }
                    }
                    $Context.Index[$IndexKey] = $Lookup
                }
                # A source joined on another field of the primary object (an Intune record on the Entra device's deviceId).
                if ($Source.PrimaryKey) {
                    $JoinKey = "join|$($Source.PrimaryKey)"
                    $JoinIds = $Context.Index[$JoinKey]
                    if ($null -eq $JoinIds) {
                        $PrimaryRows = $Context.Objects
                        $JoinIds = [string[]]::new($PrimaryRows.Count)
                        for ($i = 0; $i -lt $JoinIds.Length; $i++) { $JoinIds[$i] = "$($PrimaryRows[$i].($Source.PrimaryKey))" }
                        $Context.Index[$JoinKey] = $JoinIds
                    }
                }
            }

            $Rows = $Context.Objects
            $Count = $Ids.Length
            $Missing = if ($Op -in 'exists', 'notExists') { $null } else { $Def.Missing }
            $Vals = [object[]]::new($Count)
            $Present = 0
            for ($i = 0; $i -lt $Count; $i++) {
                $V = if ($null -eq $Lookup) { $Rows[$i] } else { $Lookup[$JoinIds[$i]] }
                if (-not $Source.Many) { foreach ($Segment in $Segments) { if ($null -eq $V) { break }; $V = $V.$Segment } }
                # assignedPlans keeps plans a licence turns off or that lapsed: only working ones count.
                if ($Def.ActivePlans) { $V = @(foreach ($Plan in $V) { if ($Plan.capabilityStatus -in 'Enabled', 'Warning') { $Plan.servicePlanId } }) }
                if ($Def.ItemPrefix) {
                    $Found = $null
                    foreach ($Item in $V) { if ("$Item".StartsWith($Def.ItemPrefix, [StringComparison]::OrdinalIgnoreCase)) { $Found = "$Item".Substring($Def.ItemPrefix.Length); break } }
                    $V = $Found
                }
                if ($null -ne $V) { $Present++ }
                $Vals[$i] = $V ?? $Missing
            }
            # No value for anyone means the data was never collected, not that nobody has it.
            if ($Def.RequireData -and $Present -eq 0) {
                throw [System.Management.Automation.ItemNotFoundException]::new("The $($Def.Source) cache for $($Context.TenantFilter) holds no '$($Node.property)' data yet.")
            }

            switch ($Op) {
                'eq' { for ($i = 0; $i -lt $Count; $i++) { if ("$($Vals[$i])" -eq $Text) { $null = $Set.Add($Ids[$i]) } } }
                'ne' { for ($i = 0; $i -lt $Count; $i++) { if ("$($Vals[$i])" -ne $Text) { $null = $Set.Add($Ids[$i]) } } }
                'in' { for ($i = 0; $i -lt $Count; $i++) { if ($ValueSet.Contains("$($Vals[$i])")) { $null = $Set.Add($Ids[$i]) } } }
                'notIn' { for ($i = 0; $i -lt $Count; $i++) { if (-not $ValueSet.Contains("$($Vals[$i])")) { $null = $Set.Add($Ids[$i]) } } }
                'startsWith' { for ($i = 0; $i -lt $Count; $i++) { if ("$($Vals[$i])".StartsWith($Text, [StringComparison]::OrdinalIgnoreCase)) { $null = $Set.Add($Ids[$i]) } } }
                'notStartsWith' { for ($i = 0; $i -lt $Count; $i++) { if (-not "$($Vals[$i])".StartsWith($Text, [StringComparison]::OrdinalIgnoreCase)) { $null = $Set.Add($Ids[$i]) } } }
                'contains' { for ($i = 0; $i -lt $Count; $i++) { if ("$($Vals[$i])".IndexOf($Text, [StringComparison]::OrdinalIgnoreCase) -ge 0) { $null = $Set.Add($Ids[$i]) } } }
                'notContains' { for ($i = 0; $i -lt $Count; $i++) { if ("$($Vals[$i])".IndexOf($Text, [StringComparison]::OrdinalIgnoreCase) -lt 0) { $null = $Set.Add($Ids[$i]) } } }
                'exists' { for ($i = 0; $i -lt $Count; $i++) { if ("$($Vals[$i])" -ne '') { $null = $Set.Add($Ids[$i]) } } }
                'notExists' { for ($i = 0; $i -lt $Count; $i++) { if ("$($Vals[$i])" -eq '') { $null = $Set.Add($Ids[$i]) } } }
                { $_ -in 'olderThan', 'newerThan' } {
                    $Cutoff = [datetime]::UtcNow.Subtract([System.Xml.XmlConvert]::ToTimeSpan($Text))
                    $Older = $Op -eq 'olderThan'
                    for ($i = 0; $i -lt $Count; $i++) {
                        $Date = $Vals[$i] -as [datetime]
                        if ($null -ne $Date -and (($Date.ToUniversalTime() -lt $Cutoff) -eq $Older)) { $null = $Set.Add($Ids[$i]) }
                    }
                }
                'containsAny' {
                    for ($i = 0; $i -lt $Count; $i++) { foreach ($Item in $Vals[$i]) { if ($ValueSet.Contains("$Item")) { $null = $Set.Add($Ids[$i]); break } } }
                }
                'containsNone' {
                    for ($i = 0; $i -lt $Count; $i++) {
                        $Found = $false
                        foreach ($Item in $Vals[$i]) { if ($ValueSet.Contains("$Item")) { $Found = $true; break } }
                        if (-not $Found) { $null = $Set.Add($Ids[$i]) }
                    }
                }
                'containsAll' {
                    $Have = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
                    for ($i = 0; $i -lt $Count; $i++) {
                        $Have.Clear()
                        foreach ($Item in $Vals[$i]) { $null = $Have.Add("$Item") }
                        if ($Have.IsSupersetOf($ValueSet)) { $null = $Set.Add($Ids[$i]) }
                    }
                }
                { $_ -in 'isEmpty', 'notEmpty' } {
                    $Empty = $Op -eq 'isEmpty'
                    for ($i = 0; $i -lt $Count; $i++) {
                        $Found = $false
                        foreach ($Item in $Vals[$i]) { if ("$Item" -ne '') { $Found = $true; break } }
                        if ($Found -ne $Empty) { $null = $Set.Add($Ids[$i]) }
                    }
                }
            }
        }
    }

    @{ Set = $Set; Children = $ChildSets }
}
