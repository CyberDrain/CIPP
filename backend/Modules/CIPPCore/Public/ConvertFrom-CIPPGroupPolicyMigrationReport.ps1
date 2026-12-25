function ConvertFrom-CIPPGroupPolicyMigrationReport {
    <#
    .SYNOPSIS
        Converts a Group Policy analytics migration report into a settings catalog policy.
    .DESCRIPTION
        Builds the policy the Intune portal's Migrate step builds from the same report, reading the setting definitions
        from the tenant. Returns the policy with the settings it migrated and the settings it could not migrate, each
        with the reason.
    .PARAMETER Report
        A groupPolicyMigrationReport read with $expand=groupPolicySettingMappings,unsupportedGroupPolicyExtensions.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]$Report,
        [Parameter(Mandatory = $true)][string]$TenantFilter
    )

    $Mappings = @($Report.groupPolicySettingMappings)
    $ById = @{}
    foreach ($Mapping in $Mappings) {
        # Graph leaves some ids empty; the id is always the MDM URI in definition-id form.
        if (-not $Mapping.intuneSettingDefinitionId -and $Mapping.mdmSettingUri) {
            $Mapping.intuneSettingDefinitionId = $Mapping.mdmSettingUri.TrimStart('.', '/').ToLowerInvariant().Replace('/', '_')
        }
        $ById[$Mapping.id] = $Mapping
    }

    $NotMigrated = [System.Collections.Generic.List[object]]::new()
    $Migrated = [System.Collections.Generic.List[object]]::new()
    $Skip = @{}
    foreach ($Mapping in $Mappings) {
        $Reason = switch ($Mapping.mdmSupportedState) {
            'supported' { if (-not $Mapping.intuneSettingDefinitionId) { 'Intune has no matching setting.' } }
            'deprecated' { 'Microsoft has retired this setting.' }
            default { 'Intune has no equivalent for this Group Policy setting.' }
        }
        if ($Reason) { $Skip[$Mapping.id] = $Reason }
    }
    foreach ($Extension in @($Report.unsupportedGroupPolicyExtensions)) {
        $NotMigrated.Add([PSCustomObject]@{ setting = $Extension.nodeName; category = $Extension.extensionType; scope = $Extension.settingScope; value = $null; reason = 'Intune cannot read this part of Group Policy.' })
    }

    # Three rounds reach the replacement, parent and required-child definitions a policy can need.
    $Defs = @{}
    $Need = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($Mapping in $Mappings) { if (-not $Skip.ContainsKey($Mapping.id)) { [void]$Need.Add($Mapping.intuneSettingDefinitionId) } }
    for ($Round = 0; $Round -lt 3 -and $Need.Count -gt 0; $Round++) {
        $Ids = @($Need)
        $Need.Clear()
        $Requests = for ($i = 0; $i -lt $Ids.Count; $i++) { @{ id = "$i"; method = 'GET'; url = "deviceManagement/configurationSettings('$($Ids[$i])')" } }
        foreach ($Response in @(New-GraphBulkRequest -tenantid $TenantFilter -Requests @($Requests))) {
            $Defs[$Ids[[int]$Response.id]] = if ($Response.status -eq 200) { $Response.body }
        }
        foreach ($Id in $Ids) {
            $Def = $Defs[$Id]
            if (-not $Def) { continue }
            $Related = @(
                if ($Def.applicability.minimumSupportedVersion -eq '88.8.88888') { "$($Id)_v2" }
                $Def.dependentOn.parentSettingId
                foreach ($Option in @($Def.options)) {
                    $Option.dependentOn.parentSettingId
                    foreach ($Child in @($Option.dependedOnBy)) { if ($Child.required) { $Child.dependedOnBy } }
                }
            )
            foreach ($RelatedId in $Related) { if ($RelatedId -and -not $Defs.ContainsKey($RelatedId)) { [void]$Need.Add($RelatedId) } }
        }
    }

    # One instance per mapping, children attached afterwards.
    $Built = @{}
    foreach ($Mapping in $Mappings) {
        if ($Skip.ContainsKey($Mapping.id)) { continue }
        $DefId = $Mapping.intuneSettingDefinitionId
        $Def = $Defs[$DefId]
        # Retired definitions carry minimumSupportedVersion 88.8.88888; the live one is <id>_v2.
        if ($Def.applicability.minimumSupportedVersion -eq '88.8.88888' -and $Defs["$($DefId)_v2"]) { $Def = $Defs["$($DefId)_v2"] }
        if (-not $Def) { $Skip[$Mapping.id] = 'This tenant has no matching Intune setting.'; continue }
        if ($Def.'@odata.type' -notmatch 'ChoiceSettingDefinition$|SimpleSettingDefinition$') { $Skip[$Mapping.id] = 'List and grouped settings are not converted yet; add this one by hand.'; continue }

        $Value = "$($Mapping.settingValue)"
        if ($Def.'@odata.type' -like '*ChoiceSettingDefinition') {
            # A GPO that turns something off ("Turn off Spotlight") maps onto an Allow* setting with the meaning reversed.
            $Flip = $Def.name -like 'Allow*' -and $Mapping.settingName -notlike 'Allow*'
            $Want = switch -regex ($Value) {
                '^(Enabled|true)$' { if ($Flip) { '0' } else { '1' } }
                '^(Disabled|false)$' { if ($Flip) { '1' } else { '0' } }
                default { $Value }
            }
            $Value = $null
            foreach ($Option in @($Def.options)) { if ("$($Option.optionValue.value)" -eq $Want) { $Value = $Option.itemId; break } }
            if (-not $Value) { $Skip[$Mapping.id] = "Intune has no option matching the Group Policy value '$($Mapping.settingValue)'."; continue }
        }
        $Built[$Mapping.id] = New-CIPPCatalogSettingInstance -Definition $Def -Value $Value
    }

    $Instances = [System.Collections.Generic.List[object]]::new()
    $SourceOf = @{}
    foreach ($Mapping in $Mappings) {
        if ($Mapping.parentId -or -not $Built.ContainsKey($Mapping.id)) { continue }
        $Instance = $Built[$Mapping.id]
        $Def = $Defs[$Instance.settingDefinitionId]
        $Children = [System.Collections.Generic.List[object]]::new()
        foreach ($ChildId in @($Mapping.childIdList)) { if ($Built.ContainsKey($ChildId)) { $Children.Add($Built[$ChildId]) } }
        if ($Instance.choiceSettingValue) {
            # Intune rejects an option whose required children are missing; an export without them gets the defaults.
            $Have = @($Children.settingDefinitionId)
            $Missing = @(foreach ($Option in @($Def.options)) {
                    if ($Option.itemId -eq $Instance.choiceSettingValue.value) { foreach ($Child in @($Option.dependedOnBy)) { if ($Child.required -and $Child.dependedOnBy -notin $Have) { $Child.dependedOnBy } } }
                })
            $Unknown = @($Missing.Where({ -not $Defs[$_] }))
            if ($Unknown.Count) { $Skip[$Mapping.id] = 'Intune needs a related setting this tenant does not have.'; continue }
            foreach ($ChildDefId in $Missing) {
                $ChildDef = $Defs[$ChildDefId]
                $Children.Add((New-CIPPCatalogSettingInstance -Definition $ChildDef -Value $(if ($ChildDef.'@odata.type' -like '*Choice*') { $ChildDef.defaultOptionId } else { $ChildDef.defaultValue.value })))
            }
            $Instance.choiceSettingValue.children = @($Children)
        }
        $Instances.Add($Instance)
        $SourceOf[$Instance.settingDefinitionId] = $Mapping
    }

    # Wrap each setting in the parent its definition (or chosen option) depends on, siblings sharing one parent.
    $Deps = @{}
    foreach ($Instance in $Instances) {
        $Def = $Defs[$Instance.settingDefinitionId]
        $Dep = @($Def.dependentOn)[0]
        if (-not $Dep) { foreach ($Option in @($Def.options)) { if ($Option.itemId -eq $Instance.choiceSettingValue.value) { $Dep = @($Option.dependentOn)[0] } } }
        $Deps[$Instance.settingDefinitionId] = $Dep
    }
    $Top = [ordered]@{}
    $NestedUnder = @{}
    $Ordered = @($Instances.Where({ -not $Deps[$_.settingDefinitionId].parentSettingId })) + @($Instances.Where({ $Deps[$_.settingDefinitionId].parentSettingId }))
    foreach ($Instance in $Ordered) {
        $Mapping = $SourceOf[$Instance.settingDefinitionId]
        $Dep = $Deps[$Instance.settingDefinitionId]
        if (-not $Dep.parentSettingId) {
            if ($Top.Contains($Instance.settingDefinitionId)) { $Skip[$Mapping.id] = 'Another setting in this GPO sets the same Intune setting.'; continue }
            $Top[$Instance.settingDefinitionId] = $Instance
            continue
        }
        if (-not $Defs[$Dep.parentSettingId]) { $Skip[$Mapping.id] = 'Intune needs a parent setting this tenant does not have.'; continue }
        if (-not $Top.Contains($Dep.parentSettingId)) {
            $Top[$Dep.parentSettingId] = New-CIPPCatalogSettingInstance -Definition $Defs[$Dep.parentSettingId] -Value $Dep.dependentOn
        }
        $Parent = $Top[$Dep.parentSettingId].choiceSettingValue
        # The portal nests a child under a parent value the GPO contradicts and Intune then rejects the whole policy.
        if ($Parent.value -ne $Dep.dependentOn) { $Skip[$Mapping.id] = "Only applies when '$($Defs[$Dep.parentSettingId].displayName)' allows it, and this GPO turns that off."; continue }
        if (-not $NestedUnder[$Dep.parentSettingId]) { $NestedUnder[$Dep.parentSettingId] = [System.Collections.Generic.List[object]]::new() }
        $NestedUnder[$Dep.parentSettingId].Add($Instance)
    }
    foreach ($ParentId in $NestedUnder.Keys) {
        $Parent = $Top[$ParentId].choiceSettingValue
        $Parent.children = @(@($Parent.children) + $NestedUnder[$ParentId])
    }

    foreach ($Mapping in $Mappings) {
        $Row = [PSCustomObject]@{ setting = $Mapping.settingName; category = $Mapping.settingCategory; scope = $Mapping.settingScope; value = $Mapping.settingValue; reason = $Skip[$Mapping.id] }
        if ($Skip.ContainsKey($Mapping.id)) { $NotMigrated.Add($Row) }
        elseif ($Mapping.parentId -and $Skip.ContainsKey($Mapping.parentId)) { $Row.reason = 'Part of a setting that was not migrated.'; $NotMigrated.Add($Row) }
        else { $Migrated.Add($Row) }
    }

    [PSCustomObject]@{
        displayName = $Report.displayName
        policy      = [ordered]@{
            name              = $Report.displayName
            description       = "Migrated from the Group Policy object '$($Report.displayName)'."
            platforms         = 'windows10'
            technologies      = 'mdm'
            settings          = @(foreach ($Instance in $Top.Values) { [ordered]@{ '@odata.type' = '#microsoft.graph.deviceManagementConfigurationSetting'; settingInstance = $Instance } })
            templateReference = @{ templateId = '' }
        }
        migrated    = @($Migrated)
        notMigrated = @($NotMigrated)
    }
}
