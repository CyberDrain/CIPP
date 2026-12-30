function ConvertTo-CIPPPlistSettingInstance {
    <#
    .SYNOPSIS
        Builds the settings catalog instance for one configuration profile value.
    .DESCRIPTION
        Throws an ArgumentException with the reason when the value does not fit the definition. Choices match the
        value to an option, lists take an array, and groups take a dictionary (one entry), an array of dictionaries
        (one entry each) or, for definitions keyed by name (allowed system extensions per team), one entry per key.
    .PARAMETER Node
        The plist value element.
    .PARAMETER Path
        The value's path in the payload, lowercase and written the way setting definitions write it (offsetUri).
    .PARAMETER DisplayPath
        The same path with the profile's own key names, for the result rows.
    .PARAMETER Context
        As for ConvertFrom-CIPPPlistDict.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]$Definition,
        [Parameter(Mandatory = $true)][System.Xml.XmlElement]$Node,
        [Parameter(Mandatory = $true)][string]$Path,
        [string]$DisplayPath,
        [Parameter(Mandatory = $true)][hashtable]$Context
    )
    $Type = $Definition.'@odata.type'
    $Scalars = 'string', 'integer', 'real', 'true', 'false', 'date', 'data'

    if ($Type -like '*SettingGroupCollectionDefinition') {
        $Entries = [System.Collections.Generic.List[object]]::new()
        $KeyDef = $null
        foreach ($Id in @($Definition.childIds)) { if ($Id -like '*_keytobereplaced') { $KeyDef = $Context.Defs[$Id] } }
        if ($Node.LocalName -eq 'dict' -and $KeyDef) {
            # Keyed by name: each key becomes an entry holding the name and its value, typed through a picker
            # (Extensible SSO's extension data) when the definition has one.
            $Picker = $null
            $Direct = [System.Collections.Generic.List[object]]::new()
            $Picked = [System.Collections.Generic.HashSet[string]]::new()
            foreach ($Id in @($Definition.childIds)) {
                $Def = $Context.Defs[$Id]
                if ($Def -and $Id -like '*$typepicker') { $Picker = $Def; foreach ($Option in @($Def.options)) { foreach ($Dep in @($Option.dependedOnBy)) { if ($Dep.dependedOnBy) { [void]$Picked.Add($Dep.dependedOnBy) } } } }
            }
            foreach ($Id in @($Definition.childIds)) {
                $Def = $Context.Defs[$Id]
                if ($Def -and $Def -ne $KeyDef -and $Def -ne $Picker -and -not $Picked.Contains($Id) -and $Context.Rel[$Id] -eq "$Path/{0}") { $Direct.Add($Def) }
            }
            $Name = $null
            foreach ($Child in $Node.ChildNodes) {
                if ($Child -isnot [System.Xml.XmlElement]) { continue }
                if ($Child.LocalName -eq 'key') { $Name = $Child.InnerText; continue }
                if ($null -eq $Name) { continue }
                $EntryDisplay = "$DisplayPath/$Name"
                $ValueInstance = $null
                $Reason = 'Intune cannot store this value.'
                foreach ($Def in $Direct) {
                    try { $ValueInstance = ConvertTo-CIPPPlistSettingInstance -Definition $Def -Node $Child -Path "$Path/{0}" -DisplayPath $EntryDisplay -Context $Context; break } catch { $Reason = $_.Exception.Message }
                }
                if (-not $ValueInstance -and $Picker) {
                    # The value's own plist type picks the option first: an integer is not stored as text.
                    $Kind = switch ($Child.LocalName) { 'integer' { 'Integer' } 'true' { 'Choice' } 'false' { 'Choice' } 'array' { 'Collection' } 'dict' { 'Group' } default { 'String' } }
                    $Pairs = foreach ($Option in @($Picker.options)) { foreach ($Dep in @($Option.dependedOnBy)) { if ($Dep.dependedOnBy -and $Context.Defs[$Dep.dependedOnBy]) { @{ Option = $Option; Def = $Context.Defs[$Dep.dependedOnBy] } } } }
                    $Ordered = @(@($Pairs).Where({ "$($_.Def.'@odata.type')$($_.Def.valueDefinition.'@odata.type')" -match $Kind })) + @(@($Pairs).Where({ "$($_.Def.'@odata.type')$($_.Def.valueDefinition.'@odata.type')" -notmatch $Kind }))
                    foreach ($Pair in $Ordered) {
                        try {
                            $Inner = ConvertTo-CIPPPlistSettingInstance -Definition $Pair.Def -Node $Child -Path "$Path/{0}" -DisplayPath $EntryDisplay -Context $Context
                            $ValueInstance = New-CIPPCatalogSettingInstance -Definition $Picker -Value $Pair.Option.itemId -Children @($Inner)
                            break
                        } catch { $Reason = $_.Exception.Message }
                    }
                }
                if ($ValueInstance) {
                    $Entries.Add(@((New-CIPPCatalogSettingInstance -Definition $KeyDef -Value $Name), $ValueInstance))
                } else {
                    $Context.Problems.Add([PSCustomObject]@{ setting = $EntryDisplay; value = $null; reason = $Reason })
                }
                $Name = $null
            }
        } elseif ($Node.LocalName -eq 'dict') {
            $Entries.Add(@(ConvertFrom-CIPPPlistDict -Dict $Node -Path $Path -DisplayPath $DisplayPath -Group $Definition -Context $Context))
        } elseif ($Node.LocalName -eq 'array') {
            $Index = 0
            foreach ($Item in $Node.ChildNodes) {
                if ($Item -isnot [System.Xml.XmlElement]) { continue }
                if ($Item.LocalName -ne 'dict') { throw [System.ArgumentException]::new('Intune expects a list of dictionaries here.') }
                $Entries.Add(@(ConvertFrom-CIPPPlistDict -Dict $Item -Path "$Path/[{0}]" -DisplayPath "$DisplayPath[$Index]" -Group $Definition -Context $Context))
                $Index++
            }
        } else {
            throw [System.ArgumentException]::new("Intune expects a dictionary here, the profile has a $($Node.LocalName).")
        }
        if ($Entries.Count -eq 0) { throw [System.ArgumentException]::new('The profile sets an empty list, which Intune cannot store.') }
        return New-CIPPCatalogSettingInstance -Definition $Definition -Value $Entries
    }

    $IsList = $Type -like '*CollectionDefinition'
    if ($IsList -and $Node.LocalName -ne 'array') { throw [System.ArgumentException]::new("Intune expects a list here, the profile has a $($Node.LocalName).") }
    $Items = if ($IsList) { @(@($Node.ChildNodes).Where({ $_ -is [System.Xml.XmlElement] })) } else { @($Node) }
    $Items = @($Items)
    if ($Items.Count -eq 0) { throw [System.ArgumentException]::new('The profile sets an empty list, which Intune cannot store.') }

    $Texts = foreach ($Item in $Items) {
        if ($Item.LocalName -notin $Scalars) { throw [System.ArgumentException]::new("Intune expects a single value here, the profile has a $($Item.LocalName).") }
        switch ($Item.LocalName) {
            'true' { 'true' }
            'false' { 'false' }
            'string' { $Item.InnerText }
            'data' { $Item.InnerText -replace '\s', '' }
            default { $Item.InnerText.Trim() }
        }
    }
    $Texts = @($Texts)

    $Values = if ($Type -like '*Choice*') {
        foreach ($Text in $Texts) {
            # A boolean can be a 1/0 option and a 1/0 integer a true/false one.
            $Alternates = @($Text) + @(switch ($Text) { 'true' { '1' } 'false' { '0' } '1' { 'true' } '0' { 'false' } })
            $ItemId = $null
            foreach ($Alternate in $Alternates) { foreach ($Option in @($Definition.options)) { if ("$($Option.optionValue.value)" -ceq $Alternate) { $ItemId = $Option.itemId; break } }; if ($ItemId) { break } }
            if (-not $ItemId) { foreach ($Option in @($Definition.options)) { if ("$($Option.optionValue.value)" -eq $Text) { $ItemId = $Option.itemId; break } } }
            if (-not $ItemId) { throw [System.ArgumentException]::new("Intune has no option '$Text' for this setting.") }
            $ItemId
        }
    } elseif ($Definition.valueDefinition.'@odata.type' -like '*Integer*') {
        foreach ($Index in 0..($Items.Count - 1)) {
            $Number = 0.0
            if ($Items[$Index].LocalName -notin 'integer', 'real', 'string' -or -not [double]::TryParse($Texts[$Index], [System.Globalization.NumberStyles]::Float, [cultureinfo]::InvariantCulture, [ref]$Number) -or $Number -ne [Math]::Floor($Number)) {
                throw [System.ArgumentException]::new("Intune expects a whole number here, the profile has '$($Texts[$Index])'.")
            }
            $Minimum = $Definition.valueDefinition.minimumValue
            $Maximum = $Definition.valueDefinition.maximumValue
            if (($null -ne $Minimum -and $Number -lt $Minimum) -or ($null -ne $Maximum -and $Number -gt $Maximum)) {
                throw [System.ArgumentException]::new("Intune only accepts $Minimum to $Maximum here, the profile has $($Texts[$Index]).")
            }
            [int64]$Number
        }
    } else {
        $Texts
    }

    $Context.Converted.Add([PSCustomObject]@{ setting = $DisplayPath; value = $Texts -join '; '; note = $null })
    New-CIPPCatalogSettingInstance -Definition $Definition -Value $(if ($IsList) { @($Values) } else { @($Values)[0] })
}
