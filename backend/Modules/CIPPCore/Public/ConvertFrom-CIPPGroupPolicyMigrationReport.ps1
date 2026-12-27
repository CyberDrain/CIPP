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
    .PARAMETER GpoSettings
        Security policy read from the GPO itself: UserRights (right -> '*<SID>' entries; the report only carries account
        names, which are localised and need a domain to resolve), Account (password policy name -> number) and
        SecurityOptions (option name -> DisplayName, Number, String, Strings).
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]$Report,
        [Parameter(Mandatory = $true)][string]$TenantFilter,
        [hashtable]$GpoSettings = @{}
    )
    $UserRights = $GpoSettings.UserRights ?? @{}
    $Account = $GpoSettings.Account ?? @{}
    $SecurityOptions = $GpoSettings.SecurityOptions ?? @{}

    $Mappings = @($Report.groupPolicySettingMappings)
    $ById = @{}
    foreach ($Mapping in $Mappings) {
        # Graph leaves some ids empty; the id is always the MDM URI in definition-id form, with {tenantid} where a
        # node is named after a tenant (Windows Hello for Business).
        if (-not $Mapping.intuneSettingDefinitionId -and $Mapping.mdmSettingUri) {
            $Mapping.intuneSettingDefinitionId = ($Mapping.mdmSettingUri.TrimStart('.', '/') -replace '/[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}/', '/{tenantid}/').ToLowerInvariant().Replace('/', '_')
        }
        $ById[$Mapping.id] = $Mapping
    }

    $NotMigrated = [System.Collections.Generic.List[object]]::new()
    $Migrated = [System.Collections.Generic.List[object]]::new()
    $Skip = @{}
    $Notes = @{}
    $Catalog = Get-CIPPIntuneDefinitionIndex

    # Group Policy analytics leaves most security policy unmapped although the setting catalog has it. These are matched
    # by right, password policy or security option name, and take the raw value from the GPO, which the CSP uses as is.
    $Supplied = @{}
    $Prefix = 'device_vendor_msft_policy_config_'
    $RightIds = @{
        SeTrustedCredManAccessPrivilege = 'accesscredentialmanagerastrustedcaller'; SeNetworkLogonRight = 'accessfromnetwork'; SeTcbPrivilege = 'actaspartoftheoperatingsystem'
        SeIncreaseQuotaPrivilege = 'adjustmemoryquotasforprocess'; SeInteractiveLogonRight = 'allowlocallogon'; SeBackupPrivilege = 'backupfilesanddirectories'
        SeChangeNotifyPrivilege = 'bypasstraversechecking'; SeSystemtimePrivilege = 'changesystemtime'; SeTimeZonePrivilege = 'changetimezone'
        SeCreateGlobalPrivilege = 'createglobalobjects'; SeCreatePagefilePrivilege = 'createpagefile'; SeCreatePermanentPrivilege = 'createpermanentsharedobjects'
        SeCreateSymbolicLinkPrivilege = 'createsymboliclinks'; SeCreateTokenPrivilege = 'createtoken'; SeDebugPrivilege = 'debugprograms'
        SeDenyNetworkLogonRight = 'denyaccessfromnetwork'; SeDenyInteractiveLogonRight = 'denylocallogon'; SeDenyBatchLogonRight = 'denylogonasbatchjob'
        SeDenyServiceLogonRight = 'denylogonasservice'; SeDenyRemoteInteractiveLogonRight = 'denyremotedesktopserviceslogon'; SeEnableDelegationPrivilege = 'enabledelegation'
        SeAuditPrivilege = 'generatesecurityaudits'; SeImpersonatePrivilege = 'impersonateclient'; SeIncreaseWorkingSetPrivilege = 'increaseprocessworkingset'
        SeIncreaseBasePriorityPrivilege = 'increaseschedulingpriority'; SeLoadDriverPrivilege = 'loadunloaddevicedrivers'; SeLockMemoryPrivilege = 'lockmemory'
        SeBatchLogonRight = 'logonasbatchjob'; SeServiceLogonRight = 'logonasservice'; SeSecurityPrivilege = 'manageauditingandsecuritylog'
        SeManageVolumePrivilege = 'managevolume'; SeSystemEnvironmentPrivilege = 'modifyfirmwareenvironment'; SeRelabelPrivilege = 'modifyobjectlabel'
        SeProfileSingleProcessPrivilege = 'profilesingleprocess'; SeSystemProfilePrivilege = 'profilesystemperformance'; SeRemoteShutdownPrivilege = 'remoteshutdown'
        SeAssignPrimaryTokenPrivilege = 'replaceprocessleveltoken'; SeRestorePrivilege = 'restorefilesanddirectories'; SeShutdownPrivilege = 'shutdownthesystem'
        SeTakeOwnershipPrivilege = 'takeownership'
    }
    $AccountPolicies = 'ClearTextPassword', 'PasswordComplexity', 'MinimumPasswordLength', 'MinimumPasswordAge', 'MaximumPasswordAge', 'PasswordHistorySize', 'AllowAdministratorLockout'
    # Security options without a display name in the GPO, by their system access policy name.
    $SystemAccessIds = @{
        EnableAdminAccount = 'accounts_enableadministratoraccountstatus'; EnableGuestAccount = 'accounts_enableguestaccountstatus'
        NewAdministratorName = 'accounts_renameadministratoraccount'; NewGuestName = 'accounts_renameguestaccount'
        LSAAnonymousNameLookup = 'networkaccess_allowanonymoussidornametranslation'
    }
    $OptionIds = $null
    foreach ($Mapping in $Mappings) {
        if ($Mapping.mdmSupportedState -eq 'supported') { continue }
        $Name = "$($Mapping.settingName)"
        $Id = if ($RightIds.ContainsKey($Name) -and $UserRights.ContainsKey($Name)) { "$($Prefix)userrights_$($RightIds[$Name])" }
        elseif ($Name -in $AccountPolicies -and $Account.ContainsKey($Name)) {
            $Supplied[$Mapping.id] = @{ Number = $Account[$Name] }
            "$($Prefix)devicelock_$($Name.ToLowerInvariant())"
        } elseif ($SecurityOptions.ContainsKey($Name)) {
            $Supplied[$Mapping.id] = $SecurityOptions[$Name]
            if ($SystemAccessIds.ContainsKey($Name)) { "$($Prefix)localpoliciessecurityoptions_$($SystemAccessIds[$Name])" }
            elseif ($Catalog) {
                if ($null -eq $OptionIds) {
                    $OptionIds = @{}
                    foreach ($Key in $Catalog.Keys) { if ($Key.StartsWith("$($Prefix)localpoliciessecurityoptions_", [StringComparison]::OrdinalIgnoreCase)) { $OptionIds[($Catalog[$Key].displayName -replace '[^A-Za-z0-9]', '').ToLowerInvariant()] = $Key } }
                }
                $OptionIds[("$($SecurityOptions[$Name].DisplayName)" -replace '[^A-Za-z0-9]', '').ToLowerInvariant()]
            }
        }
        if (-not $Id) { $Supplied.Remove($Mapping.id); continue }
        $Mapping.intuneSettingDefinitionId = $Id
        $Mapping.mdmSupportedState = 'supported'
        $Notes[$Mapping.id] = 'Matched by CIPP: Group Policy analytics has no match for this setting.'
    }

    foreach ($Mapping in $Mappings) {
        $Reason = switch ($Mapping.mdmSupportedState) {
            'supported' { if (-not $Mapping.intuneSettingDefinitionId) { 'Intune has no matching setting.' } }
            'deprecated' { 'Microsoft has retired this setting.' }
            default { 'Intune has no equivalent for this Group Policy setting.' }
        }
        if ($Reason) { $Skip[$Mapping.id] = $Reason }
    }

    # Group Policy analytics maps most Google Chrome policies to the Microsoft Edge setting of the same name, and keeps
    # ids of Office settings whose ADMX category has since been renamed. Both are found in the setting catalog by
    # scope, ADMX file and policy name. A policy's own id beats its options' ids, which end the same way; a tie is no match.
    $Lookups = @{}
    if ($Catalog) {
        foreach ($Mapping in $Mappings) {
            $Id = $Mapping.intuneSettingDefinitionId
            if ($Skip.ContainsKey($Mapping.id) -or -not $Mapping.mdmSettingUri -or $Id -notmatch '^(device|user)_vendor_msft_policy_config_([^~]+)~') { continue }
            $IsChrome = $Mapping.settingCategory -like 'Google/Google Chrome*'
            if (-not ($IsChrome -and $Matches[2] -like 'microsoft_edge*') -and $Catalog.ContainsKey($Id)) { continue }
            $Prefix = "$($Matches[1])_vendor_msft_policy_config_$(if ($IsChrome) { 'chromeintune' } else { $Matches[2] })"
            if (-not $Lookups[$Prefix]) { $Lookups[$Prefix] = [System.Collections.Generic.List[object]]::new() }
            $Lookups[$Prefix].Add(@{ Mapping = $Mapping; IsChrome = $IsChrome; Suffix = '_' + $Mapping.mdmSettingUri.Split('/')[-1]; Found = [System.Collections.Generic.List[string]]::new() })
        }
    }
    if ($Lookups.Count) {
        foreach ($Key in $Catalog.Keys) {
            foreach ($Prefix in $Lookups.Keys) {
                if (-not $Key.StartsWith($Prefix, [StringComparison]::OrdinalIgnoreCase)) { continue }
                foreach ($Lookup in $Lookups[$Prefix]) { if ($Key.EndsWith($Lookup.Suffix, [StringComparison]::OrdinalIgnoreCase)) { $Lookup.Found.Add($Key) } }
            }
        }
        foreach ($Lookup in $Lookups.Values.ForEach({ $_ })) {
            $Pick = $null
            $Fewest = [int]::MaxValue
            foreach ($Key in $Lookup.Found) {
                $Parts = $Key.Substring($Key.LastIndexOf('~')).Split('_').Count
                if ($Parts -lt $Fewest) { $Fewest = $Parts; $Pick = $Key } elseif ($Parts -eq $Fewest) { $Pick = $null }
            }
            if ($Pick) { $Lookup.Mapping.intuneSettingDefinitionId = $Pick }
            elseif ($Lookup.IsChrome) { $Skip[$Lookup.Mapping.id] = 'Intune matched this Chrome setting to Microsoft Edge and has no single Chrome setting for it.' }
        }
    }

    # A supported setting under a parent Intune has no equivalent for stands on its own (Defender's cloud block level).
    $IsRoot = @{}
    foreach ($Mapping in $Mappings) { $IsRoot[$Mapping.id] = -not $Mapping.parentId -or $Skip.ContainsKey($Mapping.parentId) }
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
                if ($Def.'@odata.type' -like '*SettingGroupCollectionDefinition') { $Def.childIds }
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
        $Type = $Def.'@odata.type'
        $ListReason = 'Intune stores this list in a form CIPP cannot convert yet; add it by hand.'
        $EmptyReason = 'This GPO sets an empty list (no one, or nothing), which Intune cannot store.'

        if ($Supplied.ContainsKey($Mapping.id)) {
            $Raw = $Supplied[$Mapping.id]
            $Value = $null
            if ($Type -like '*SimpleSettingCollectionDefinition') {
                if (@($Raw.Strings).Count -eq 0) { $Skip[$Mapping.id] = $EmptyReason; continue }
                $Value = @($Raw.Strings)
            }
            elseif ($Type -like '*ChoiceSettingDefinition') { foreach ($Option in @($Def.options)) { if ($null -ne $Raw.Number -and "$($Option.optionValue.value)" -eq "$($Raw.Number)") { $Value = $Option.itemId; break } } }
            elseif ($Def.valueDefinition.'@odata.type' -like '*Integer*') {
                $Min = $Def.valueDefinition.minimumValue
                $Max = $Def.valueDefinition.maximumValue
                if ($null -ne $Raw.Number -and ($null -eq $Min -or [int64]$Raw.Number -ge $Min) -and ($null -eq $Max -or [int64]$Raw.Number -le $Max)) { $Value = [int64]$Raw.Number }
            } elseif ($null -ne $Raw.String) { $Value = $Raw.String }
            if ($null -eq $Value) { $Skip[$Mapping.id] = 'CIPP could not translate this Group Policy value for Intune.'; continue }
            $Built[$Mapping.id] = New-CIPPCatalogSettingInstance -Definition $Def -Value $Value
            continue
        }

        if ($Type -like '*SimpleSettingCollectionDefinition' -or $Type -like '*SettingGroupCollectionDefinition') {
            $Raw = "$($Mapping.settingValue)"
            # A list arrives as JSON: names (user rights) or {Name, Data} entries (ADMX list boxes).
            $Items = if ($UserRights.ContainsKey("$($Mapping.settingName)")) { @($UserRights["$($Mapping.settingName)"]) }
            elseif ($Raw.StartsWith('[')) { @($Raw | ConvertFrom-Json) }
            elseif ($Raw) { @($Raw) }
            else { @() }
            if ($Items.Count -eq 0) { $Skip[$Mapping.id] = $EmptyReason; continue }
            if ($Type -like '*SimpleSettingCollectionDefinition') {
                if (@($Items.Where({ $_ -isnot [string] -and $null -ne $_.Name })).Count) { $Skip[$Mapping.id] = $ListReason; continue }
                $Values = @(foreach ($Item in $Items) { if ($Item -is [string]) { $Item -replace '^(BUILTIN|NT AUTHORITY)\\', '' } else { "$($Item.Data)" } })
                if ($RightIds.ContainsKey("$($Mapping.settingName)") -and @($Values.Where({ $_ -like '`*S-1-5-21-*' -or $_ -notlike '`*S-1-*' })).Count) { $Notes[$Mapping.id] = "$($Notes[$Mapping.id]) Includes domain accounts or account names, which only resolve on domain or hybrid-joined devices.".Trim() }
                $Built[$Mapping.id] = New-CIPPCatalogSettingInstance -Definition $Def -Value $Values
            } else {
                $KeyDef = $Defs[@(@($Def.childIds).Where({ $_ -like '*_key' }))[0] ?? '']
                $ValueDef = $Defs[@(@($Def.childIds).Where({ $_ -like '*_value' }))[0] ?? '']
                if (@($Def.childIds).Count -ne 2 -or -not $KeyDef -or -not $ValueDef -or @($Items.Where({ $_ -is [string] -or $null -eq $_.Name })).Count) { $Skip[$Mapping.id] = $ListReason; continue }
                $Entries = [System.Collections.Generic.List[object]]::new()
                foreach ($Item in $Items) { $Entries.Add(@((New-CIPPCatalogSettingInstance -Definition $KeyDef -Value $Item.Name), (New-CIPPCatalogSettingInstance -Definition $ValueDef -Value $Item.Data))) }
                $Built[$Mapping.id] = New-CIPPCatalogSettingInstance -Definition $Def -Value $Entries
            }
            continue
        }
        if ($Type -notmatch 'ChoiceSettingDefinition$|SimpleSettingDefinition$') { $Skip[$Mapping.id] = $ListReason; continue }

        $Value = "$($Mapping.settingValue)"
        if ($Type -like '*ChoiceSettingDefinition') {
            # A GPO that turns something off ("Turn off Spotlight") maps onto a native Allow* setting with the meaning
            # reversed. ADMX-backed settings mirror the policy itself, so Enabled is always 1 there.
            $Flip = $Def.name -like 'Allow*' -and $Mapping.settingName -notlike 'Allow*' -and $Def.id -notmatch '_admx_|~policy~'
            $Want = switch -regex ($Value) {
                '^(Enabled|true)$' { if ($Flip) { '0' } else { '1' } }
                '^(Disabled|false)$' { if ($Flip) { '1' } else { '0' } }
                default { $Value }
            }
            # Some dropdowns arrive as the option's text, and keyed options (Defender threat levels) as "<key>=<value>".
            $Text = $Want.Trim().TrimEnd('.')
            $Boolean = switch ($Want) { '1' { 'true' } '0' { 'false' } }
            $Keyed = if ($Mapping.settingName -match '/([^/]+)$') { "$($Matches[1])=$Want" }
            $Value = $null
            foreach ($Option in @($Def.options)) { if ("$($Option.optionValue.value)" -eq $Want) { $Value = $Option.itemId; break } }
            if (-not $Value) { foreach ($Option in @($Def.options)) { if ("$($Option.displayName)".Trim().TrimEnd('.') -eq $Text) { $Value = $Option.itemId; break } } }
            if (-not $Value -and $Boolean) { foreach ($Option in @($Def.options)) { if ("$($Option.optionValue.value)" -eq $Boolean) { $Value = $Option.itemId; break } } }
            if (-not $Value -and $Keyed) { foreach ($Option in @($Def.options)) { if ("$($Option.optionValue.value)" -eq $Keyed) { $Value = $Option.itemId; break } } }
            if (-not $Value) { $Skip[$Mapping.id] = "Intune has no option matching the Group Policy value '$($Mapping.settingValue)'."; continue }
        } elseif (-not $Mapping.settingCategory) {
            # Security policy strings arrive quoted the way the GPO report shows them ("Administrator").
            $Value = $Value -replace '^"(.*)"$', '$1'
        }
        $Built[$Mapping.id] = New-CIPPCatalogSettingInstance -Definition $Def -Value $Value
    }

    # Group Policy analytics nests some options under a policy whose Intune setting stands alone (SmartScreen's "Warn
    # and prevent bypass"); a child only stays nested when its definition depends on the parent's.
    foreach ($Mapping in $Mappings) {
        if ($IsRoot[$Mapping.id] -or -not $Built.ContainsKey($Mapping.id) -or -not $Built.ContainsKey($Mapping.parentId)) { continue }
        $ChildDef = $Defs[$Built[$Mapping.id].settingDefinitionId]
        $ParentDef = $Defs[$Built[$Mapping.parentId].settingDefinitionId]
        $Belongs = $false
        foreach ($Dep in @($ChildDef.dependentOn) + @(@($ChildDef.options).ForEach({ $_.dependentOn }))) { if ($Dep.parentSettingId -eq $ParentDef.id) { $Belongs = $true } }
        foreach ($Option in @($ParentDef.options)) { foreach ($Child in @($Option.dependedOnBy)) { if ($Child.dependedOnBy -eq $ChildDef.id) { $Belongs = $true } } }
        if (-not $Belongs) { $IsRoot[$Mapping.id] = $true }
    }

    $Instances = [System.Collections.Generic.List[object]]::new()
    $SourceOf = @{}
    foreach ($Mapping in $Mappings) {
        if (-not $IsRoot[$Mapping.id] -or -not $Built.ContainsKey($Mapping.id)) { continue }
        $Instance = $Built[$Mapping.id]
        $Def = $Defs[$Instance.settingDefinitionId]
        $Children = [System.Collections.Generic.List[object]]::new()
        foreach ($ChildId in @($Mapping.childIdList)) { if ($Built.ContainsKey($ChildId) -and -not $IsRoot[$ChildId]) { $Children.Add($Built[$ChildId]) } }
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
        # A group parent (Defender's threat severity actions) holds its children in a single entry.
        $IsGroup = $Defs[$Dep.parentSettingId].'@odata.type' -like '*SettingGroupCollectionDefinition'
        if (-not $Top.Contains($Dep.parentSettingId)) {
            $Top[$Dep.parentSettingId] = New-CIPPCatalogSettingInstance -Definition $Defs[$Dep.parentSettingId] -Value $(if ($IsGroup) { , @(, @()) } else { $Dep.dependentOn })
        }
        $Parent = $Top[$Dep.parentSettingId].choiceSettingValue
        # The portal nests a child under a parent value the GPO contradicts and Intune then rejects the whole policy.
        if (-not $IsGroup -and $Parent.value -ne $Dep.dependentOn) { $Skip[$Mapping.id] = "Only applies when '$($Defs[$Dep.parentSettingId].displayName)' allows it, and this GPO turns that off."; continue }
        if (-not $NestedUnder[$Dep.parentSettingId]) { $NestedUnder[$Dep.parentSettingId] = [System.Collections.Generic.List[object]]::new() }
        $NestedUnder[$Dep.parentSettingId].Add($Instance)
    }
    foreach ($ParentId in $NestedUnder.Keys) {
        $Parent = $Top[$ParentId].choiceSettingValue ?? $Top[$ParentId].groupSettingCollectionValue[0]
        $Parent.children = @(@($Parent.children) + $NestedUnder[$ParentId])
    }

    foreach ($Mapping in $Mappings) {
        $Row = [PSCustomObject]@{ setting = $Mapping.settingName; category = $Mapping.settingCategory; scope = $Mapping.settingScope; value = $Mapping.settingValue; reason = $Skip[$Mapping.id]; note = $Notes[$Mapping.id] }
        if ($Skip.ContainsKey($Mapping.id)) { $NotMigrated.Add($Row) }
        elseif (-not $IsRoot[$Mapping.id] -and $Skip.ContainsKey($Mapping.parentId)) { $Row.reason = 'Part of a setting that was not migrated.'; $NotMigrated.Add($Row) }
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
