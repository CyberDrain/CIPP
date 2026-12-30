function ConvertFrom-CIPPPlistDict {
    <#
    .SYNOPSIS
        Converts the keys of one configuration profile dictionary into settings catalog setting instances.
    .DESCRIPTION
        Matches each key, by its path in the payload, to the setting definitions the group being built may hold, builds
        its value with ConvertTo-CIPPPlistSettingInstance and nests each setting under the choice it depends on. A key
        that fits more than one definition takes the one that converts with the fewest problems. Keys Intune has no
        setting for are added to the context's problems; a dictionary with no setting of its own (the sections of a
        Microsoft Defender profile) is walked into.
    .PARAMETER Dict
        The plist dict element.
    .PARAMETER Path
        The dictionary's path in the payload, lowercase and written the way setting definitions write it (offsetUri).
        Empty for the payload itself.
    .PARAMETER DisplayPath
        The same path with the profile's own key names and list positions, for the result rows.
    .PARAMETER Group
        The group setting definition being filled, or a stand-in with an id and childIds for a payload's top level.
    .PARAMETER Context
        Defs (id -> definition), Rel (id -> lowercase path), Scopes (cache of paths per group), Optional (keys Intune
        has no setting for that can be left out, with the note to show) and the Problems and Converted row lists.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][System.Xml.XmlElement]$Dict,
        [string]$Path = '',
        [string]$DisplayPath = '',
        [Parameter(Mandatory = $true)]$Group,
        [Parameter(Mandatory = $true)][hashtable]$Context
    )

    # The settings a group may hold: its children and, through the options of child choices, their dependants.
    $Scope = $Context.Scopes[$Group.id]
    if (-not $Scope) {
        $Scope = @{}
        $Seen = [System.Collections.Generic.HashSet[string]]::new()
        $Queue = [System.Collections.Generic.Queue[string]]::new()
        foreach ($Id in @($Group.childIds)) { if ($Id) { $Queue.Enqueue($Id) } }
        while ($Queue.Count) {
            $Id = $Queue.Dequeue()
            $Def = $Context.Defs[$Id]
            if (-not $Def -or -not $Seen.Add($Id)) { continue }
            $Rel = $Context.Rel[$Id]
            if (-not $Scope[$Rel]) { $Scope[$Rel] = [System.Collections.Generic.List[object]]::new() }
            $Scope[$Rel].Add($Def)
            foreach ($Option in @($Def.options)) { foreach ($Dep in @($Option.dependedOnBy)) { if ($Dep.dependedOnBy) { $Queue.Enqueue($Dep.dependedOnBy) } } }
        }
        $Context.Scopes[$Group.id] = $Scope
    }

    $Built = [System.Collections.Generic.List[object]]::new()
    $KeyPaths = [System.Collections.Generic.HashSet[string]]::new()
    $Name = $null
    foreach ($Node in $Dict.ChildNodes) {
        if ($Node -isnot [System.Xml.XmlElement]) { continue }
        if ($Node.LocalName -eq 'key') { $Name = $Node.InnerText; continue }
        if ($null -eq $Name) { continue }
        $Key = $Name
        $Name = $null
        # Intune writes a payload's own Payload* keys itself.
        if (-not $Path -and $Key -like 'Payload*') { continue }
        $KeyPath = if ($Path) { "$Path/$($Key.ToLowerInvariant())" } else { $Key.ToLowerInvariant() }
        $KeyDisplay = if ($DisplayPath) { "$DisplayPath/$Key" } else { $Key }
        [void]$KeyPaths.Add($KeyPath)

        $Candidates = $Scope[$KeyPath]
        if (-not $Candidates) {
            $Inside = $false
            if ($Node.LocalName -eq 'dict') { foreach ($ScopePath in $Scope.Keys) { if ($ScopePath.StartsWith("$KeyPath/", [StringComparison]::Ordinal)) { $Inside = $true; break } } }
            $Skip = $null
            foreach ($Rule in $Context.Optional) { if ($KeyPath -like $Rule.Path -and (-not $Rule.Value -or $Node.LocalName -eq $Rule.Value)) { $Skip = $Rule; break } }
            if ($Inside) {
                foreach ($Instance in @(ConvertFrom-CIPPPlistDict -Dict $Node -Path $KeyPath -DisplayPath $KeyDisplay -Group $Group -Context $Context)) {
                    $Built.Add(@{ Instance = $Instance; Def = $Context.Defs[$Instance.settingDefinitionId] })
                }
            } elseif ($Skip) {
                $Context.Converted.Add([PSCustomObject]@{ setting = $KeyDisplay; value = $Node.InnerText; note = $Skip.Note })
            } else {
                $Context.Problems.Add([PSCustomObject]@{ setting = $KeyDisplay; value = $null; reason = 'Intune has no setting for this key.' })
            }
            continue
        }

        # Each attempt's rows are set aside, so only the chosen definition's rows are kept.
        $Attempts = foreach ($Def in $Candidates) {
            $ProblemMark = $Context.Problems.Count
            $ConvertedMark = $Context.Converted.Count
            $Instance = $null
            $Reason = $null
            try {
                $Instance = ConvertTo-CIPPPlistSettingInstance -Definition $Def -Node $Node -Path $KeyPath -DisplayPath $KeyDisplay -Context $Context
            } catch {
                $Reason = $_.Exception.Message
            }
            $Attempt = @{
                Def       = $Def
                Instance  = $Instance
                Reason    = $Reason
                Problems  = $Context.Problems.GetRange($ProblemMark, $Context.Problems.Count - $ProblemMark)
                Converted = $Context.Converted.GetRange($ConvertedMark, $Context.Converted.Count - $ConvertedMark)
            }
            $Context.Problems.RemoveRange($ProblemMark, $Context.Problems.Count - $ProblemMark)
            $Context.Converted.RemoveRange($ConvertedMark, $Context.Converted.Count - $ConvertedMark)
            $Attempt
            if ($Instance -and $Attempt.Problems.Count -eq 0) { break }
        }
        $Pick = $null
        foreach ($Attempt in @($Attempts)) {
            if ($Attempt.Instance -and (-not $Pick -or $Attempt.Problems.Count -lt $Pick.Problems.Count)) { $Pick = $Attempt }
        }
        if (-not $Pick) {
            $Context.Problems.Add([PSCustomObject]@{ setting = $KeyDisplay; value = $null; reason = @($Attempts)[0].Reason })
            continue
        }
        $Context.Problems.AddRange($Pick.Problems)
        $Context.Converted.AddRange($Pick.Converted)
        $Built.Add(@{ Instance = $Pick.Instance; Def = $Pick.Def })
    }

    # A setting that depends on a choice in the same dictionary (a Defender exclusion's path on its type) goes under it.
    $ById = @{}
    foreach ($Entry in $Built) { if ($Entry.Def) { $ById[$Entry.Def.id] = $Entry } }
    $Children = @{}
    $Top = [System.Collections.Generic.List[object]]::new()
    foreach ($Entry in $Built) {
        $Parent = $null
        $Wanted = $null
        foreach ($Dep in @(@($Entry.Def.dependentOn) + @(@($Entry.Def.options).ForEach({ $_.dependentOn })))) {
            if ($Dep.parentSettingId -and $Dep.parentSettingId -ne $Entry.Def.id -and $ById.ContainsKey($Dep.parentSettingId) -and $ById[$Dep.parentSettingId].Instance.choiceSettingValue) {
                $Parent = $ById[$Dep.parentSettingId]
                $Wanted = $Dep.dependentOn
                break
            }
        }
        if (-not $Parent) { $Top.Add($Entry.Instance); continue }
        if ($Wanted -ne $Parent.Def.id -and $Wanted -ne $Parent.Instance.choiceSettingValue.value) {
            $Option = @(@($Parent.Def.options).Where({ $_.itemId -eq $Wanted }))[0]
            $Context.Problems.Add([PSCustomObject]@{ setting = "$DisplayPath/$($Entry.Def.displayName)".TrimStart('/'); value = $null; reason = "Intune only accepts this setting when '$($Parent.Def.displayName)' is '$($Option.displayName ?? $Wanted)'." })
            continue
        }
        if (-not $Children[$Parent.Def.id]) { $Children[$Parent.Def.id] = [System.Collections.Generic.List[object]]::new() }
        $Children[$Parent.Def.id].Add($Entry.Instance)
    }

    # Intune rejects an option whose required settings are missing; a profile without them gets the defaults.
    foreach ($Entry in $Built) {
        $Value = $Entry.Instance.choiceSettingValue
        if (-not $Value) { continue }
        $Have = [System.Collections.Generic.List[object]]::new()
        if ($Children[$Entry.Def.id]) { $Have.AddRange($Children[$Entry.Def.id]) }
        foreach ($Option in @($Entry.Def.options)) {
            if ($Option.itemId -ne $Value.value) { continue }
            foreach ($Dep in @($Option.dependedOnBy)) {
                if (-not $Dep.dependedOnBy) { continue }
                $ChildDef = $Context.Defs[$Dep.dependedOnBy]
                if (-not $Dep.required -or -not $ChildDef -or $Dep.dependedOnBy -in @($Have.settingDefinitionId)) { continue }
                $Have.Add((New-CIPPCatalogSettingInstance -Definition $ChildDef -Value $(if ($ChildDef.'@odata.type' -like '*Choice*') { $ChildDef.defaultOptionId } else { $ChildDef.defaultValue.value })))
            }
        }
        if ($Have.Count) { $Value.children = @($Have) }
    }

    # Intune also rejects a group without the keys it requires. Intune's default could change what the profile does, so it is not filled in.
    foreach ($Dep in @($Group.dependedOnBy)) {
        if (-not $Dep.required) { continue }
        $ChildDef = $Context.Defs[$Dep.dependedOnBy]
        $ChildPath = "$($Context.Rel[$Dep.dependedOnBy])"
        if (-not $ChildDef -or $ChildPath.Substring(0, [Math]::Max(0, $ChildPath.LastIndexOf('/'))) -ne $Path -or $KeyPaths.Contains($ChildPath)) { continue }
        $Context.Problems.Add([PSCustomObject]@{ setting = "$DisplayPath/$($ChildDef.displayName)".TrimStart('/'); value = $null; reason = "Intune requires this setting here, and the profile leaves it out." })
    }
    $Top
}
