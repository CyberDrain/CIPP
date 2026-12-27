function Compare-CIPPAutoSensitivityLabelPolicy {
    <#
    .SYNOPSIS
        Compares an auto-labeling policy template with a tenant's labels, auto-labeling policies and rules and works out the ordered writes that bring the policy in line.
    .DESCRIPTION
        Makes no call to Microsoft: the caller passes the tenant's Get-Label, Get-AutoSensitivityLabelPolicy and Get-AutoSensitivityLabelRule rows (all rules of the tenant, because a rule name belongs to one rule in the whole tenant) and has already filled the template's %variables%.
        A missing policy is created in simulation with its rules. An existing policy, in simulation, on or off, only gains what the template states: missing workloads, missing rules, one replacement of a rule's whole condition when it differs, and the label and overwrite settings. Nothing the template does not state is removed, a policy is never widened, and its mode is never sent unless PolicyMode asks for it. When a policy with rules is in simulation after the writes, the last write starts a new simulation.
        PolicyMode (a baseline option) is Leave by default: the mode is not graded and never sent. With Simulation, a policy that is on or off gets one Set-AutoSensitivityLabelPolicy -Mode TestWithoutNotifications as the first write (every other write then lands on a policy in simulation) and is otherwise graded as a policy in simulation; it gets that write even when every other write is held (label missing, rule name taken, narrower scope), the state and message still name why, and a policy being deleted gets nothing. With On, a policy that is not on is not in line (state NotOn when nothing else is to be written) and nothing is written for the mode: this standard never turns a policy on.
        A rule condition is compared in a canonical form: keys without case, numbers as text, minconfidence and maxconfidence ignored where a confidencelevel is given, a missing classifiertype as Content, rulePackId and group names ignored, a lone Or group as the flat list, information types by name and classifiers by id, and the order of types, groups and sub-conditions ignored.
        Throws an ArgumentException when the template cannot be deployed to any tenant. Returns Name, State (Missing, LabelMissing, PendingDeletion, RuleNameTaken, ScopeDiffers, NotOn, Drift or InSync), Message, Differences, Extras, Warnings and Writes (the cmdlets and parameters to send in order, empty when nothing is to be written).
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] $Template,
        [Parameter(Mandatory)] [AllowNull()] [AllowEmptyCollection()] $Labels,
        [Parameter(Mandatory)] [AllowNull()] [AllowEmptyCollection()] $Policies,
        [Parameter(Mandatory)] [AllowNull()] [AllowEmptyCollection()] $Rules,
        [ValidateSet('Leave', 'Simulation', 'On')] [string] $PolicyMode = 'Leave'
    )

    $PsObjectType = [System.Management.Automation.PSCustomObject]
    $Workloads = [ordered]@{ Exchange = 'Exchange'; SharePoint = 'SharePoint'; OneDriveForBusiness = 'OneDrive' }
    $LocationFields = @{ Exchange = 'ExchangeLocation'; SharePoint = 'SharePointLocation'; OneDriveForBusiness = 'OneDriveLocation' }
    $PrefixWorkloads = @{ Exchange = 'Exchange'; SharePoint = 'SharePoint'; OneDrive = 'OneDriveForBusiness' }
    $TemplateFields = [System.Collections.Generic.HashSet[string]]::new([string[]]@('Name', 'Comment', 'ApplySensitivityLabel', 'OverwriteLabel', 'ApplySensitivityLabelOverwriteWorkloads', 'ExchangeLocation', 'SharePointLocation', 'OneDriveLocation', 'Rules', 'GUID'), [System.StringComparer]::OrdinalIgnoreCase)
    $RuleFields = [System.Collections.Generic.HashSet[string]]::new([string[]]@('Name', 'Workload', 'AdvancedRule', 'Disabled'), [System.StringComparer]::OrdinalIgnoreCase)

    $Name = [string]$Template.Name
    if ($Template -isnot $PsObjectType -or [string]::IsNullOrWhiteSpace($Name)) {
        throw [System.ArgumentException]::new('Nothing was written: the template needs the Name of the auto-labeling policy.')
    }
    foreach ($Property in $Template.PSObject.Properties) {
        if ($Property.Name -eq 'Mode') {
            throw [System.ArgumentException]::new("Nothing was written: the template holds 'Mode'. A template holds no mode: a deploy always creates the policy in simulation and never changes the mode of an existing policy.")
        }
        if (-not $TemplateFields.Contains($Property.Name)) {
            throw [System.ArgumentException]::new("Nothing was written: the template holds '$($Property.Name)', which CIPP does not deploy. A template holds Name, Comment, ApplySensitivityLabel, OverwriteLabel, ApplySensitivityLabelOverwriteWorkloads, ExchangeLocation, SharePointLocation, OneDriveLocation and Rules.")
        }
    }
    $Reference = $Template.ApplySensitivityLabel
    if ($Reference -isnot $PsObjectType -or [string]::IsNullOrWhiteSpace([string]$Reference.DisplayName)) {
        throw [System.ArgumentException]::new('Nothing was written: ApplySensitivityLabel needs the DisplayName of the label, and a ParentDisplayName for a sublabel.')
    }
    $LabelPath = if ($Reference.ParentDisplayName) { "$($Reference.ParentDisplayName) / $($Reference.DisplayName)" } else { "$($Reference.DisplayName)" }

    $Held = [System.Collections.Generic.List[string]]::new()
    foreach ($Workload in $Workloads.Keys) {
        $Field = $LocationFields[$Workload]
        if ($null -eq $Template.PSObject.Properties[$Field]) { continue }
        if (@($Template.$Field).Count -ne 1 -or "$(@($Template.$Field)[0])" -ne 'All') {
            throw [System.ArgumentException]::new("Nothing was written: $Field must be [`"All`"], or left out. Specific sites, accounts and exceptions belong to one tenant, so a template cannot carry them.")
        }
        $Held.Add($Workload)
    }

    $StatesOverwrite = $null -ne $Template.PSObject.Properties['OverwriteLabel']
    if (-not $StatesOverwrite -and $null -ne $Template.PSObject.Properties['ApplySensitivityLabelOverwriteWorkloads']) {
        throw [System.ArgumentException]::new('Nothing was written: OverwriteLabel and ApplySensitivityLabelOverwriteWorkloads are one setting: a template that holds the workloads must hold OverwriteLabel too.')
    }
    $WantOverwrite = $false
    $WantWorkloads = [System.Collections.Generic.SortedSet[string]]::new([System.StringComparer]::Ordinal)
    if ($StatesOverwrite) {
        if ($Template.OverwriteLabel -isnot [bool]) { throw [System.ArgumentException]::new('Nothing was written: OverwriteLabel must be true or false.') }
        $WantOverwrite = $Template.OverwriteLabel
        $Listed = if ($Template.ApplySensitivityLabelOverwriteWorkloads -is [string]) { $Template.ApplySensitivityLabelOverwriteWorkloads.Split(',') } else { @($Template.ApplySensitivityLabelOverwriteWorkloads) }
        foreach ($Entry in $Listed) {
            $Entry = "$Entry".Trim()
            if (-not $Entry -or $Entry -eq 'None') { continue }
            $Known = $null
            foreach ($Workload in $Workloads.Keys) { if ($Workload -eq $Entry) { $Known = $Workload } }
            if (-not $Known) { throw [System.ArgumentException]::new("Nothing was written: ApplySensitivityLabelOverwriteWorkloads names '$Entry'. It can name Exchange, SharePoint and OneDriveForBusiness, or be None.") }
            $null = $WantWorkloads.Add($Known)
        }
        $Everywhere = $WantWorkloads.Count -eq 3
        $EmailOnly = $WantWorkloads.Count -eq 1 -and $WantWorkloads.Contains('Exchange')
        if ($WantOverwrite -and -not $EmailOnly) {
            throw [System.ArgumentException]::new("Nothing was written: OverwriteLabel true replaces labels in email only, so the template must also hold ApplySensitivityLabelOverwriteWorkloads 'Exchange'. To replace lower-priority labels everywhere use OverwriteLabel false with 'Exchange, SharePoint, OneDriveForBusiness'.")
        }
        if (-not $WantOverwrite -and $WantWorkloads.Count -gt 0 -and -not $Everywhere) {
            throw [System.ArgumentException]::new("Nothing was written: with OverwriteLabel false, ApplySensitivityLabelOverwriteWorkloads must be 'Exchange, SharePoint, OneDriveForBusiness' (replace lower-priority labels everywhere) or None. Microsoft refuses any other mix.")
        }
    }
    $WireWorkloads = if ($WantWorkloads.Count -eq 0) { 'None' } else { [string]::Join(',', $WantWorkloads) }
    if ($WantWorkloads.Count -eq 3) { $WireWorkloads = 'Exchange,SharePoint,OneDriveForBusiness' }

    if ($null -eq $Template.PSObject.Properties['Rules'] -or $null -eq $Template.PSObject.Properties['Rules'].Value) {
        throw [System.ArgumentException]::new('Nothing was written: the template needs Rules, a list with one entry per rule (an empty list for a policy with no rules).')
    }
    $TemplateRules = @($Template.Rules)
    $RuleNames = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    $RuleWorkloads = @{}
    foreach ($TemplateRule in $TemplateRules) {
        if ($TemplateRule -isnot $PsObjectType -or [string]::IsNullOrWhiteSpace([string]$TemplateRule.Name)) {
            throw [System.ArgumentException]::new('Nothing was written: each entry in Rules needs a Name.')
        }
        foreach ($Property in $TemplateRule.PSObject.Properties) {
            if (-not $RuleFields.Contains($Property.Name)) { throw [System.ArgumentException]::new("Nothing was written: rule '$($TemplateRule.Name)' holds '$($Property.Name)', which CIPP does not deploy. A rule holds Name, Workload, AdvancedRule and Disabled.") }
        }
        $Known = $null
        foreach ($Workload in $Workloads.Keys) { if ($Workload -eq "$($TemplateRule.Workload)") { $Known = $Workload } }
        if (-not $Known) { throw [System.ArgumentException]::new("Nothing was written: rule '$($TemplateRule.Name)' needs a Workload of Exchange, SharePoint or OneDriveForBusiness.") }
        $RuleWorkloads["$($TemplateRule.Name)"] = $Known
        if ($TemplateRule.AdvancedRule -isnot $PsObjectType -or $TemplateRule.AdvancedRule.Condition -isnot $PsObjectType) {
            throw [System.ArgumentException]::new("Nothing was written: rule '$($TemplateRule.Name)' needs an AdvancedRule object with a Condition.")
        }
        if ($null -ne $TemplateRule.PSObject.Properties['Disabled'] -and $TemplateRule.Disabled -isnot [bool]) {
            throw [System.ArgumentException]::new("Nothing was written: Disabled on rule '$($TemplateRule.Name)' must be true or false.")
        }
        if (-not $RuleNames.Add([string]$TemplateRule.Name)) { throw [System.ArgumentException]::new("Nothing was written: two rules are named '$($TemplateRule.Name)'. Rule names are unique in a tenant.") }
    }

    $Policy = $null
    foreach ($Candidate in $Policies) { if ($Candidate.Name -eq $Name) { $Policy = $Candidate; $Name = [string]$Candidate.Name; break } }
    if ($Policy -and -not $Policy.Guid) { throw "Cannot read auto-labeling policy '$Name': the policy row has no Guid." }

    $RulesByName = @{}
    $OwnRules = [System.Collections.Generic.List[object]]::new()
    foreach ($Row in $Rules) {
        if (-not $Row.Name) { continue }
        $RulesByName["$($Row.Name)"] = $Row
        if ($Policy -and ($Row.ParentPolicyName -eq $Name -or "$($Row.Policy)" -eq "$($Policy.Guid)")) { $OwnRules.Add($Row) }
    }

    $Items = [System.Collections.Generic.List[object]]::new()
    foreach ($TemplateRule in $TemplateRules) { $Items.Add([pscustomobject]@{ Side = 'Template'; Rule = [string]$TemplateRule.Name; Condition = $TemplateRule.AdvancedRule.Condition }) }
    $Unreadable = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($Row in $OwnRules) {
        $Condition = $null
        if ($Row.AdvancedRule -is [string] -and -not [string]::IsNullOrWhiteSpace($Row.AdvancedRule)) {
            try { $Condition = ([CIPP.CippJson]::ConvertFromJson($Row.AdvancedRule)).Condition } catch { $null = $Unreadable.Add([string]$Row.Name) }
        } else {
            $null = $Unreadable.Add([string]$Row.Name)
        }
        $Items.Add([pscustomobject]@{ Side = 'Tenant'; Rule = [string]$Row.Name; Condition = $Condition })
    }
    $Canonical = @{ Template = @{}; Tenant = @{} }
    $ClassifierNames = @{}
    foreach ($Item in $Items) {
        if ($Item.Condition -isnot $PsObjectType) { continue }
        $Nodes = [System.Collections.Generic.List[object]]::new()
        $Parents = [System.Collections.Generic.List[int]]::new()
        $Nodes.Add($Item.Condition)
        $Parents.Add(-1)
        for ($Index = 0; $Index -lt $Nodes.Count; $Index++) {
            foreach ($Child in $Nodes[$Index].SubConditions) {
                if ($Child -is $PsObjectType) { $Nodes.Add($Child); $Parents.Add($Index) }
            }
        }
        $Children = [object[]]::new($Nodes.Count)
        for ($Index = $Nodes.Count - 1; $Index -ge 0; $Index--) {
            $Node = $Nodes[$Index]
            $Text = $null
            if ($Node.ConditionName) {
                if ("$($Node.ConditionName)" -eq 'ContentContainsSensitiveInformation') {
                    $Entries = [System.Collections.Generic.List[object]]::new()
                    $FlatTypes = [System.Collections.Generic.List[object]]::new()
                    foreach ($Entry in $Node.Value) {
                        if ($null -ne $Entry.PSObject.Properties['Groups']) { $Entries.Add([pscustomobject]@{ Operator = "$($Entry.Operator)"; Groups = @($Entry.Groups) }) } else { $FlatTypes.Add($Entry) }
                    }
                    if ($FlatTypes.Count -gt 0) { $Entries.Add([pscustomobject]@{ Operator = 'And'; Groups = @([pscustomobject]@{ Operator = 'Or'; Sensitivetypes = @($FlatTypes) }) }) }
                    $EntryTexts = [System.Collections.Generic.SortedSet[string]]::new([System.StringComparer]::Ordinal)
                    foreach ($Entry in $Entries) {
                        $GroupTexts = [System.Collections.Generic.SortedSet[string]]::new([System.StringComparer]::Ordinal)
                        foreach ($Group in $Entry.Groups) {
                            $TypeTexts = [System.Collections.Generic.SortedSet[string]]::new([System.StringComparer]::Ordinal)
                            foreach ($Type in $Group.Sensitivetypes) {
                                $TypeName = "$($Type.Name)"
                                $TypeId = "$($Type.Id)"
                                $IsClassifier = $Type.Classifiertype -and "$($Type.Classifiertype)" -ne 'Content'
                                if ($Item.Side -eq 'Template') {
                                    if ([string]::IsNullOrWhiteSpace($TypeName)) { throw [System.ArgumentException]::new("Nothing was written: rule '$($Item.Rule)' has an information type or classifier with no Name. Microsoft needs the Name of every entry.") }
                                    if ($IsClassifier -and [string]::IsNullOrWhiteSpace($TypeId)) { throw [System.ArgumentException]::new("Nothing was written: rule '$($Item.Rule)' uses the trainable classifier '$TypeName' without its Id.") }
                                    if ($IsClassifier) {
                                        if (-not $ClassifierNames.ContainsKey($Item.Rule)) { $ClassifierNames[$Item.Rule] = [System.Collections.Generic.List[string]]::new() }
                                        $ClassifierNames[$Item.Rule].Add($TypeName)
                                    }
                                }
                                $TypeText = if ($IsClassifier) {
                                    if ($TypeId) { "c:$($TypeId.ToLowerInvariant())" } else { "cn:$($TypeName.ToLowerInvariant())" }
                                } else {
                                    $Level = "$($Type.Confidencelevel)".ToLowerInvariant()
                                    $Confidence = if ($Level) { $Level } else { "$($Type.Minconfidence)-$($Type.Maxconfidence)" }
                                    $Minimum = if ($null -ne $Type.Mincount) { "$($Type.Mincount)" } else { '1' }
                                    $Maximum = if ($null -ne $Type.Maxcount) { "$($Type.Maxcount)" } else { '-1' }
                                    "t:$($TypeName.ToLowerInvariant())|$Minimum|$Maximum|$Confidence"
                                }
                                $null = $TypeTexts.Add($TypeText)
                            }
                            $GroupOperator = if ($TypeTexts.Count -eq 1) { 'or' } else { "$($Group.Operator)".ToLowerInvariant() }
                            $null = $GroupTexts.Add("g:$GroupOperator($([string]::Join(',', $TypeTexts)))")
                        }
                        $EntryOperator = if ($GroupTexts.Count -eq 1) { 'and' } else { "$($Entry.Operator)".ToLowerInvariant() }
                        $null = $EntryTexts.Add("e:$EntryOperator[$([string]::Join(',', $GroupTexts))]")
                    }
                    $Text = "sit:$([string]::Join(',', $EntryTexts))"
                } else {
                    $Parts = [System.Collections.Generic.SortedSet[string]]::new([System.StringComparer]::Ordinal)
                    foreach ($Property in $Node.PSObject.Properties) {
                        if ($Property.Name -eq 'ConditionName') { continue }
                        $Values = [System.Collections.Generic.SortedSet[string]]::new([System.StringComparer]::Ordinal)
                        foreach ($Value in $Property.Value) {
                            $null = $Values.Add($(if ($Value -is [string] -or $Value -is [ValueType]) { "$Value" } else { [CIPP.CippJson]::ToJson($Value, 20) }))
                        }
                        if ($Values.Count -gt 0) { $null = $Parts.Add("$($Property.Name.ToLowerInvariant())=$([string]::Join('|', $Values))") }
                    }
                    $Text = "$("$($Node.ConditionName)".ToLowerInvariant()):$([string]::Join(',', $Parts))"
                }
            } else {
                $Operator = "$($Node.Operator)".ToLowerInvariant()
                $Parts = $Children[$Index]
                if ($null -eq $Parts) { $Parts = [System.Collections.Generic.SortedSet[string]]::new() }
                $Text = "$Operator($([string]::Join(',', $Parts)))"
            }
            if ($Parents[$Index] -ge 0) {
                if (-not $Children[$Parents[$Index]]) { $Children[$Parents[$Index]] = [System.Collections.Generic.SortedSet[string]]::new([System.StringComparer]::Ordinal) }
                $null = $Children[$Parents[$Index]].Add($Text)
            } else {
                $Canonical[$Item.Side][$Item.Rule] = $Text
            }
        }
    }

    $LabelsByGuid = @{}
    $GroupIds = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($Label in $Labels) {
        if ($Label.Guid) { $LabelsByGuid["$($Label.Guid)"] = $Label }
        if ($Label.ParentId) { $null = $GroupIds.Add("$($Label.ParentId)") }
    }
    $Match = $null
    foreach ($Label in $Labels) {
        if ($Label.DisplayName -ne $Reference.DisplayName -or $Label.Mode -eq 'PendingDeletion' -or $GroupIds.Contains("$($Label.Guid)")) { continue }
        $Parent = if ($Label.ParentId) { $LabelsByGuid["$($Label.ParentId)"] }
        if (($Reference.ParentDisplayName -and $Parent.DisplayName -eq $Reference.ParentDisplayName) -or (-not $Reference.ParentDisplayName -and -not $Label.ParentId)) { $Match = $Label; break }
    }

    $Notes = [System.Collections.Generic.List[string]]::new()
    $Extras = [System.Collections.Generic.List[string]]::new()
    $Warnings = [System.Collections.Generic.List[string]]::new()
    $Differences = [System.Collections.Generic.List[string]]::new()
    $Writes = [System.Collections.Generic.List[object]]::new()
    $State = $null
    $ResetMode = $PolicyMode -eq 'Simulation' -and $Policy -and "$($Policy.Mode)" -in @('Enable', 'Disable')
    $ModeWrite = [pscustomobject]@{ Cmdlet = 'Set-AutoSensitivityLabelPolicy'; Params = [ordered]@{ Identity = $Name; Mode = 'TestWithoutNotifications' }; Summary = 'set it back to simulation'; Doing = 'setting the policy back to simulation' }

    $Taken = [System.Collections.Generic.List[string]]::new()
    foreach ($TemplateRule in $TemplateRules) {
        $Existing = $RulesByName["$($TemplateRule.Name)"]
        if (-not $Existing) { continue }
        $Own = $Policy -and ($Existing.ParentPolicyName -eq $Name -or "$($Existing.Policy)" -eq "$($Policy.Guid)")
        if (-not $Own) {
            $Owner = if ($Existing.ParentPolicyName) { "$($Existing.ParentPolicyName)" } else { "$($Existing.Policy)" }
            $Taken.Add("the rule name '$($TemplateRule.Name)' already belongs to auto-labeling policy '$Owner'")
        } elseif ($Existing.LogicalWorkload -and "$($Existing.LogicalWorkload)" -ne $RuleWorkloads["$($TemplateRule.Name)"]) {
            $Taken.Add("rule '$($TemplateRule.Name)' in this policy covers $($Workloads["$($Existing.LogicalWorkload)"] ?? $Existing.LogicalWorkload), and the template's covers $($Workloads[$RuleWorkloads["$($TemplateRule.Name)"]])")
        }
    }

    if ($Policy -and $Policy.Mode -eq 'PendingDeletion') {
        $State = 'PendingDeletion'
        $Notes.Add("Nothing was written: auto-labeling policy '$Name' is being deleted. Try again after it disappears.")
        $Differences.Add('Policy')
    } elseif (-not $Match) {
        $State = 'LabelMissing'
        $Notes.Add("Nothing was written: the label '$LabelPath' does not exist in this tenant, is a label group or is being deleted. Deploy the label first.$(if ($LabelPath -match '%[^%\s]+%') { ' The label name holds a variable that has no value for this tenant; set it under custom variables.' })")
        $Differences.Add('Label')
    } elseif ($Taken.Count -gt 0) {
        $State = 'RuleNameTaken'
        $Notes.Add("Nothing was written: $($Taken -join '; and '). Rule names are unique in a tenant: rename the rule in the template, or remove it from the other policy in Purview.")
        $Differences.Add('Rules')
    } elseif (-not $Policy) {
        $Missing = [System.Collections.Generic.List[string]]::new()
        foreach ($Workload in $Workloads.Keys) { if ($Workload -in $RuleWorkloads.Values -and $Workload -notin $Held) { $Missing.Add($Workloads[$Workload]) } }
        $Differences.Add('Policy')
        if ($Held.Count -eq 0 -or $Missing.Count -gt 0 -or ($WantOverwrite -and 'Exchange' -notin $Held)) {
            $State = 'Missing'
            $Because = if ($Held.Count -eq 0) { 'it holds no location' } elseif ($Missing.Count -gt 0) { "it holds no location for $($Missing -join ' and ')" } else { 'OverwriteLabel true replaces labels on email and Microsoft needs an Exchange location for it' }
            $Fields = foreach ($Workload in $Workloads.Keys) { if ($Workload -notin $Held -and ($Workload -in $RuleWorkloads.Values -or ($WantOverwrite -and $Workload -eq 'Exchange'))) { "`"$($LocationFields[$Workload])`": [`"All`"]" } }
            $Notes.Add("Nothing was written: auto-labeling policy '$Name' does not exist, and this template can update a policy named '$Name' but cannot create one, because $Because. Add $($Fields ? ($Fields -join ' and ') : 'a location, for example "SharePointLocation": ["All"],') to the template, or create the policy in Purview.")
        } else {
            $State = 'Missing'
            $PolicyParams = [ordered]@{ Name = $Name; ApplySensitivityLabel = "$($Match.Guid)"; Mode = 'TestWithoutNotifications' }
            if ($PolicyMode -eq 'On') { $Differences.Add('Mode') }
            foreach ($Workload in $Held) { $PolicyParams[$LocationFields[$Workload]] = 'All' }
            if ($StatesOverwrite -and ($WantOverwrite -or $WantWorkloads.Count -gt 0)) {
                $PolicyParams['OverwriteLabel'] = $WantOverwrite
                $PolicyParams['ApplySensitivityLabelOverwriteWorkloads'] = $WireWorkloads
            }
            if (-not [string]::IsNullOrWhiteSpace([string]$Template.Comment)) { $PolicyParams['Comment'] = [string]$Template.Comment }
            $Writes.Add([pscustomobject]@{ Cmdlet = 'New-AutoSensitivityLabelPolicy'; Params = $PolicyParams; Summary = "created the policy '$Name' in simulation"; Doing = "creating the policy '$Name'" })
            foreach ($TemplateRule in $TemplateRules) {
                $RuleParams = [ordered]@{ Name = [string]$TemplateRule.Name; Policy = $Name; Workload = $RuleWorkloads["$($TemplateRule.Name)"]; AdvancedRule = ([CIPP.CippJson]::ToJson($TemplateRule.AdvancedRule, 100) ?? (ConvertTo-Json -InputObject $TemplateRule.AdvancedRule -Depth 100 -Compress)) }
                if ($TemplateRule.Disabled -eq $true) { $RuleParams['Disabled'] = $true }
                $Writes.Add([pscustomobject]@{ Cmdlet = 'New-AutoSensitivityLabelRule'; RuleName = [string]$TemplateRule.Name; Params = $RuleParams; Summary = "added the rule '$($TemplateRule.Name)'"; Doing = "adding the rule '$($TemplateRule.Name)'" })
                foreach ($Classifier in $ClassifierNames["$($TemplateRule.Name)"]) { $Warnings.Add("Rule '$($TemplateRule.Name)' uses the trainable classifier '$Classifier'. Microsoft does not check a classifier on write, so the tenant needs it before the deploy.") }
            }
            $Where = foreach ($Workload in $Held) { $Workloads[$Workload] }
            $RuleText = if ($TemplateRules.Count -gt 0) { " and $($TemplateRules.Count) rule$(if ($TemplateRules.Count -ne 1) { 's' })" }
            $Notes.Add("Created auto-labeling policy '$Name' in simulation for $($Where -join ' and ') with label '$LabelPath'$RuleText. $(if ($TemplateRules.Count -gt 0) { 'Its simulation was started: review the results once it has finished, then turn the policy on from Auto-labeling Policies.' })")
        }
    } else {
        $Mode = "$($Policy.Mode)"
        $Cover = @{}
        $LocationEntries = @{ Exchange = [System.Collections.Generic.List[string]]::new(); SharePoint = [System.Collections.Generic.List[string]]::new(); OneDriveForBusiness = [System.Collections.Generic.List[string]]::new() }
        $Narrow = @{ Exchange = $false; SharePoint = $false; OneDriveForBusiness = $false }
        $PolicyRestricted = $false
        foreach ($Property in $Policy.PSObject.Properties) {
            if ($Property.Name -eq 'PolicyRBACScopes') {
                foreach ($Entry in $Property.Value) { if ("$Entry") { $PolicyRestricted = $true; break } }
            } elseif ($Property.Name -eq 'PolicyConstraints' -and -not [string]::IsNullOrWhiteSpace($Property.Value)) {
                $Constraints = try { [CIPP.CippJson]::ConvertFromJson($Property.Value) } catch { $null }
                if ($null -eq $Constraints -or $Constraints.AdministrativeUnit) { $PolicyRestricted = $true }
            } elseif ($Property.Name -in 'OneDriveSharedBy', 'OneDriveSharedByMemberOf', 'ExceptIfOneDriveSharedBy', 'ExceptIfOneDriveSharedByMemberOf') {
                foreach ($Entry in $Property.Value) { if ("$Entry") { $Narrow.OneDriveForBusiness = $true; break } }
            } elseif ($Property.Name -match '^(Exchange|SharePoint|OneDrive)(Location|LocationException|AdaptiveScopes|AdaptiveScopesException|Sender|SenderException|SenderMemberOf|SenderMemberOfException)$') {
                $Workload = $PrefixWorkloads[$Matches[1]]
                $IsLocation = $Matches[2] -eq 'Location'
                foreach ($Entry in $Property.Value) {
                    if (-not "$Entry") { continue }
                    if ($IsLocation) { $LocationEntries[$Workload].Add("$Entry") } else { $Narrow[$Workload] = $true }
                }
            }
        }
        foreach ($Workload in $Workloads.Keys) {
            $Cover[$Workload] = if ($Narrow[$Workload] -or $LocationEntries[$Workload].Count -gt 1 -or ($LocationEntries[$Workload].Count -eq 1 -and $LocationEntries[$Workload][0] -ne 'All')) { 'Narrow' } elseif ($LocationEntries[$Workload].Count -eq 1) { 'All' } else { 'None' }
        }

        $Narrower = [System.Collections.Generic.List[string]]::new()
        $ToAdd = [System.Collections.Generic.List[string]]::new()
        foreach ($Workload in $Workloads.Keys) {
            if ($Workload -in $Held) {
                if ($PolicyRestricted -or $Cover[$Workload] -eq 'Narrow') { $Narrower.Add("$($Workloads[$Workload]) is limited to named sites, accounts, exclusions or scopes") } elseif ($Cover[$Workload] -eq 'None') { $ToAdd.Add($Workload) }
            } elseif ($Workload -in $RuleWorkloads.Values -and $Cover[$Workload] -eq 'None') {
                $Narrower.Add("the template has rules for $($Workloads[$Workload]) but no $($Workloads[$Workload]) location, and the policy does not cover it")
            } elseif ($Cover[$Workload] -ne 'None') {
                $Extras.Add("$($Workloads[$Workload]) location")
            }
        }
        foreach ($Row in $OwnRules) { if (-not $RuleNames.Contains([string]$Row.Name)) { $Extras.Add("rule $($Row.Name)") } }

        $EmailWithoutExchange = $WantOverwrite -and $Cover['Exchange'] -eq 'None' -and 'Exchange' -notin $ToAdd
        if ($Narrower.Count -gt 0) {
            $State = 'ScopeDiffers'
            $Notes.Add("Nothing was written: in auto-labeling policy '$Name', $($Narrower -join '; and '). CIPP never widens a policy. Review the policy's locations in Purview, or take that location out of the template.")
            $Differences.Add('Scope')
        } elseif ($EmailWithoutExchange) {
            $State = 'ScopeDiffers'
            $Notes.Add("Nothing was written: the template replaces labels on email only (OverwriteLabel true), and Microsoft refuses that on a policy with no Exchange location, which auto-labeling policy '$Name' does not have. Add the Exchange location to the policy in Purview, or deploy a template without the email-only setting.")
            $Differences.Add('Scope')
        } else {
            $Done = [System.Collections.Generic.List[string]]::new()
            $Identity = $Name
            $AddParameter = @{ Exchange = 'AddExchangeLocation'; SharePoint = 'AddSharePointLocation'; OneDriveForBusiness = 'AddOneDriveLocation' }
            if ($ResetMode) {
                $Writes.Add($ModeWrite)
                $Done.Add('set it back to simulation')
                $Differences.Add('Mode')
            }
            foreach ($Workload in $ToAdd) {
                $Writes.Add([pscustomobject]@{ Cmdlet = 'Set-AutoSensitivityLabelPolicy'; Params = [ordered]@{ Identity = $Identity; $AddParameter[$Workload] = 'All' }; Summary = "added the $($Workloads[$Workload]) location"; Doing = "adding the $($Workloads[$Workload]) location" })
                $Done.Add("added the $($Workloads[$Workload]) location")
                $Differences.Add("Location/$Workload")
            }
            $RuleSets = [System.Collections.Generic.List[object]]::new()
            $SetSentences = [System.Collections.Generic.List[string]]::new()
            $SetDifferences = [System.Collections.Generic.List[string]]::new()
            foreach ($TemplateRule in $TemplateRules) {
                $RuleName = [string]$TemplateRule.Name
                $Existing = $RulesByName[$RuleName]
                $Classified = $false
                if (-not $Existing) {
                    $RuleParams = [ordered]@{ Name = $RuleName; Policy = $Name; Workload = $RuleWorkloads[$RuleName]; AdvancedRule = ([CIPP.CippJson]::ToJson($TemplateRule.AdvancedRule, 100) ?? (ConvertTo-Json -InputObject $TemplateRule.AdvancedRule -Depth 100 -Compress)) }
                    if ($TemplateRule.Disabled -eq $true) { $RuleParams['Disabled'] = $true }
                    $Writes.Add([pscustomobject]@{ Cmdlet = 'New-AutoSensitivityLabelRule'; RuleName = [string]$TemplateRule.Name; Params = $RuleParams; Summary = "added the rule '$RuleName'"; Doing = "adding the rule '$RuleName'" })
                    $Done.Add("added rule '$RuleName'")
                    $Differences.Add("Rule/$RuleName")
                    $Classified = $true
                } else {
                    $RuleParams = [ordered]@{ Identity = $RuleName }
                    $Said = [System.Collections.Generic.List[string]]::new()
                    if ($Canonical.Tenant[$RuleName] -cne $Canonical.Template[$RuleName]) {
                        $RuleParams['AdvancedRule'] = [CIPP.CippJson]::ToJson($TemplateRule.AdvancedRule, 100) ?? (ConvertTo-Json -InputObject $TemplateRule.AdvancedRule -Depth 100 -Compress)
                        $Said.Add("changed the condition of rule '$RuleName'$(if ($Unreadable.Contains($RuleName)) { ' (its current condition could not be read)' })")
                        $SetDifferences.Add("Condition/$RuleName")
                        $Classified = $true
                    }
                    if ($null -ne $TemplateRule.PSObject.Properties['Disabled'] -and [bool]$TemplateRule.Disabled -ne ("$($Existing.Disabled)" -eq 'True')) {
                        $RuleParams['Disabled'] = [bool]$TemplateRule.Disabled
                        $Said.Add("$(if ($TemplateRule.Disabled) { 'disabled' } else { 'enabled' }) rule '$RuleName'")
                        $SetDifferences.Add("Disabled/$RuleName")
                    }
                    if ($Said.Count -gt 0) {
                        $RuleSets.Add([pscustomobject]@{ Cmdlet = 'Set-AutoSensitivityLabelRule'; RuleName = $RuleName; Params = $RuleParams; Summary = $Said -join ' and '; Doing = "changing the rule '$RuleName'" })
                        foreach ($Sentence in $Said) { $SetSentences.Add($Sentence) }
                    }
                }
                if ($Classified) {
                    foreach ($Classifier in $ClassifierNames[$RuleName]) { $Warnings.Add("Rule '$RuleName' uses the trainable classifier '$Classifier'. Microsoft does not check a classifier on write, so the tenant needs it before the deploy.") }
                }
            }
            foreach ($Write in $RuleSets) { $Writes.Add($Write) }
            foreach ($Sentence in $SetSentences) { $Done.Add($Sentence) }
            foreach ($Difference in $SetDifferences) { $Differences.Add($Difference) }

            $PolicySet = [ordered]@{ Identity = $Identity }
            $LabelNow = "$($Policy.ApplySensitivityLabel)"
            if ($LabelNow -ne "$($Match.Name)" -and $LabelNow -ne "$($Match.Guid)") {
                $PolicySet['ApplySensitivityLabel'] = "$($Match.Guid)"
                $Done.Add("changed the label to '$LabelPath'")
                $Differences.Add('Label')
            }
            if ($StatesOverwrite) {
                $NowWorkloads = [System.Collections.Generic.SortedSet[string]]::new([System.StringComparer]::Ordinal)
                $NowListed = if ($Policy.ApplySensitivityLabelOverwriteWorkloads -is [string]) { $Policy.ApplySensitivityLabelOverwriteWorkloads.Split(',') } else { @($Policy.ApplySensitivityLabelOverwriteWorkloads) }
                foreach ($Entry in $NowListed) {
                    $Entry = "$Entry".Trim()
                    foreach ($Workload in $Workloads.Keys) { if ($Workload -eq $Entry) { $null = $NowWorkloads.Add($Workload) } }
                }
                if (("$($Policy.OverwriteLabel)" -eq 'True') -ne $WantOverwrite -or -not $NowWorkloads.SetEquals($WantWorkloads)) {
                    $PolicySet['OverwriteLabel'] = $WantOverwrite
                    $PolicySet['ApplySensitivityLabelOverwriteWorkloads'] = $WireWorkloads
                    $Done.Add('changed which existing labels it replaces')
                    $Differences.Add('Overwrite')
                }
            }
            if ($PolicySet.Count -gt 1) {
                $Writes.Add([pscustomobject]@{ Cmdlet = 'Set-AutoSensitivityLabelPolicy'; Params = $PolicySet; Summary = 'changed the policy settings'; Doing = 'changing the policy settings' })
            }
            $NotOn = $PolicyMode -eq 'On' -and $Mode -ne 'Enable'
            if ($Writes.Count -eq 0 -and $NotOn) {
                $State = 'NotOn'
                $Differences.Add('Mode')
                $Notes.Add("Auto-labeling policy '$Name' already has everything the template sets, but it is $(if ($Mode -eq 'Disable') { 'off' } else { 'still in simulation' }) and this baseline expects it on. Nothing was written: $(if ($Mode -eq 'Disable') { 'on Auto-labeling Policies return it to simulation, review the results once the simulation has finished, then turn it on.' } else { 'turn it on from Auto-labeling Policies after reviewing the simulation.' })")
            } elseif ($Writes.Count -eq 0) {
                $State = 'InSync'
                $Notes.Add("Auto-labeling policy '$Name' already has everything the template sets; nothing was written.")
            } else {
                $State = 'Drift'
                $Aftermath = switch ($(if ($ResetMode) { 'TestWithoutNotifications' } else { $Mode })) {
                    'Enable' { ' This policy is on: the change applies at once, without a new simulation.' }
                    'Disable' { ' This policy is off: the change is saved and applies when the policy is turned on.' }
                    { $_ -in @('TestWithoutNotifications', 'TestWithNotifications') } { if ($TemplateRules.Count -gt 0 -or $OwnRules.Count -gt 0) { ' A new simulation was started: review the results once it has finished, then turn the policy on from Auto-labeling Policies.' } }
                }
                $Notes.Add("Updated auto-labeling policy '$Name': $($Done -join '; ').$Aftermath$(if ($NotOn) { if ($Mode -eq 'Disable') { ' It is off and this baseline expects it on: on Auto-labeling Policies return it to simulation, review the results once the simulation has finished, then turn it on.' } else { ' It is not on yet and this baseline expects it on: turn it on from Auto-labeling Policies after reviewing the simulation.' } })")
                if ($NotOn) { $Differences.Add('Mode') }
            }
            if ($Extras.Count -gt 0) { $Notes.Add("'$Name' also has $($Extras -join ', '); left as it is.") }
        }
    }

    if ($ResetMode -and $State -in @('LabelMissing', 'RuleNameTaken', 'ScopeDiffers')) {
        $Writes.Add($ModeWrite)
        $Differences.Add('Mode')
        $Notes[0] = $Notes[0] -replace '^Nothing was written:', 'Only a return to simulation is possible because'
    }
    if ($Writes.Count -gt 0 -and (-not $Policy -or $ResetMode -or $Policy.Mode -in @('TestWithoutNotifications', 'TestWithNotifications')) -and ($TemplateRules.Count -gt 0 -or $OwnRules.Count -gt 0)) {
        $Writes.Add([pscustomobject]@{ Cmdlet = 'Set-AutoSensitivityLabelPolicy'; Params = [ordered]@{ Identity = $Name; StartSimulation = $true }; Summary = 'started its simulation'; Doing = 'starting its simulation' })
    }

    [pscustomobject]@{
        Name        = $Name
        State       = $State
        Message     = $Notes -join ' '
        Differences = @($Differences)
        Extras      = @($Extras)
        Warnings    = @($Warnings)
        Writes      = @($Writes)
    }
}
