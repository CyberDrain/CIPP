function Compare-CIPPSensitivityLabelPolicy {
    <#
    .SYNOPSIS
        Compares a sensitivity label policy template with a tenant's labels and label policies and works out the one additive write that brings the policy in line.
    .DESCRIPTION
        Makes no call to Microsoft: the caller passes the tenant's Get-Label and Get-LabelPolicy rows. Labels are matched by display name under their parent, a label group is never written or graded, and the write only adds labels and sets the settings the template states. A policy with a restricted audience is never written by a template for all users.
        Throws an ArgumentException when the template cannot be deployed. Returns Name, State (Missing, LabelsMissing, PendingDeletion, ScopeDiffers, Drift or InSync), Message, Differences, MissingLabels, Extras, Warnings and Write (the cmdlet and parameters to send, or $null).
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] $Template,
        [Parameter(Mandatory)] [AllowNull()] [AllowEmptyCollection()] $Labels,
        [Parameter(Mandatory)] [AllowNull()] [AllowEmptyCollection()] $Policies
    )

    $BooleanKeys = [System.Collections.Generic.HashSet[string]]::new([string[]]@(
            'mandatory', 'disablemandatoryinoutlook', 'requiredowngradejustification', 'teamworkmandatory', 'powerbimandatory',
            'enableaudit', 'enablerevokeguisupport', 'disableshowsensitivecontent', 'hidebarbydefault'), [System.StringComparer]::OrdinalIgnoreCase)
    $LabelKeys = [System.Collections.Generic.HashSet[string]]::new([string[]]@('defaultlabelid', 'outlookdefaultlabel', 'teamworkdefaultlabelid', 'powerbidefaultlabelid'), [System.StringComparer]::OrdinalIgnoreCase)
    $TemplateFields = [System.Collections.Generic.HashSet[string]]::new([string[]]@('Name', 'Comment', 'Labels', 'ExchangeLocation', 'AdvancedSettings', 'GUID'), [System.StringComparer]::OrdinalIgnoreCase)

    $Name = [string]$Template.Name
    if ($Template -isnot [System.Management.Automation.PSCustomObject] -or [string]::IsNullOrWhiteSpace($Name)) {
        throw [System.ArgumentException]::new('Nothing was written: the template needs the Name of the label policy.')
    }
    foreach ($Property in $Template.PSObject.Properties) {
        if (-not $TemplateFields.Contains($Property.Name)) {
            throw [System.ArgumentException]::new("Nothing was written: the template holds '$($Property.Name)', which CIPP does not deploy. A template holds Name, Comment, Labels, ExchangeLocation and AdvancedSettings.")
        }
    }
    $References = @(foreach ($Reference in $Template.Labels) {
            if ($Reference -isnot [System.Management.Automation.PSCustomObject] -or [string]::IsNullOrWhiteSpace([string]$Reference.DisplayName)) {
                throw [System.ArgumentException]::new('Nothing was written: each entry in Labels needs a DisplayName, and a ParentDisplayName for a sublabel.')
            }
            $Reference
        })
    if ($References.Count -eq 0) { throw [System.ArgumentException]::new('Nothing was written: the template needs at least one label in Labels.') }
    $AllUsers = $null -ne $Template.PSObject.Properties['ExchangeLocation']
    if ($AllUsers -and (@($Template.ExchangeLocation).Count -ne 1 -or "$(@($Template.ExchangeLocation)[0])" -ne 'All')) {
        throw [System.ArgumentException]::new('Nothing was written: ExchangeLocation must be ["All"], or left out to update an existing policy without changing who gets its labels.')
    }

    if ($null -ne $Template.AdvancedSettings -and $Template.AdvancedSettings -isnot [System.Management.Automation.PSCustomObject]) {
        throw [System.ArgumentException]::new('Nothing was written: AdvancedSettings must be an object of setting names and values.')
    }
    $Stated = [ordered]@{}
    foreach ($Setting in $Template.AdvancedSettings.PSObject.Properties) {
        $Key = $Setting.Name.ToLowerInvariant()
        $Value = $Setting.Value
        if ($Key -eq 'outlookdefaultlabel' -and "$Value" -eq 'None') {
            $Stated[$Key] = 'None'
        } elseif ($LabelKeys.Contains($Key)) {
            $Target = $null
            foreach ($Reference in $References) {
                if ($Value.DisplayName -and $Reference.DisplayName -eq $Value.DisplayName -and "$($Reference.ParentDisplayName)" -eq "$($Value.ParentDisplayName)") { $Target = $Reference; break }
            }
            if (-not $Target) { throw [System.ArgumentException]::new("Nothing was written: the setting $Key must name one of the template's own labels by DisplayName and ParentDisplayName$(if ($Key -eq 'outlookdefaultlabel') { ', or be None' }).") }
            $Stated[$Key] = $Target
        } elseif ($BooleanKeys.Contains($Key)) {
            if ("$Value" -notin @('true', 'false')) { throw [System.ArgumentException]::new("Nothing was written: the setting $Key must be true or false.") }
            $Stated[$Key] = "$Value".ToLowerInvariant()
        } elseif ($Key -eq 'attachmentaction') {
            if ("$Value" -notin @('Automatic', 'Recommended')) { throw [System.ArgumentException]::new('Nothing was written: the setting attachmentaction must be Automatic or Recommended.') }
            $Stated[$Key] = [string]$Value
        } else {
            throw [System.ArgumentException]::new("Nothing was written: the setting $($Setting.Name) is not one CIPP deploys.")
        }
    }

    $LabelsByGuid = @{}
    $GroupIds = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($Label in $Labels) {
        if ($Label.Guid) { $LabelsByGuid["$($Label.Guid)"] = $Label }
        if ($Label.ParentId) { $null = $GroupIds.Add("$($Label.ParentId)") }
    }
    $Resolved = [ordered]@{}
    $Missing = [System.Collections.Generic.List[string]]::new()
    $Groups = [ordered]@{}
    foreach ($Reference in $References) {
        $Match = $null
        foreach ($Label in $Labels) {
            if ($Label.DisplayName -ne $Reference.DisplayName -or $Label.Mode -eq 'PendingDeletion') { continue }
            $Parent = if ($Label.ParentId) { $LabelsByGuid["$($Label.ParentId)"] }
            if (($Reference.ParentDisplayName -and $Parent.DisplayName -eq $Reference.ParentDisplayName) -or (-not $Reference.ParentDisplayName -and -not $Label.ParentId)) { $Match = $Label; break }
        }
        $Path = if ($Reference.ParentDisplayName) { "$($Reference.ParentDisplayName) / $($Reference.DisplayName)" } else { "$($Reference.DisplayName)" }
        if (-not $Match) {
            if (-not $Missing.Contains($Path)) { $Missing.Add($Path) }
        } elseif ($GroupIds.Contains("$($Match.Guid)")) {
            $Groups["$($Match.Guid)"] = $Path
        } elseif (-not $Resolved.Contains("$($Match.Guid)")) {
            $Resolved["$($Match.Guid)"] = [pscustomobject]@{ Label = $Match; Path = $Path; Reference = $Reference }
        }
    }

    $Policy = $null
    foreach ($Candidate in $Policies) { if ($Candidate.Name -eq $Name) { $Policy = $Candidate; $Name = [string]$Candidate.Name; break } }
    $Restricted = $false
    if ($Policy -and $AllUsers) {
        $Restricted = @($Policy.ExchangeLocation).Count -ne 1 -or "$(@($Policy.ExchangeLocation)[0])" -ne 'All'
        foreach ($Property in $Policy.PSObject.Properties) {
            if ($Property.Name -eq 'ExchangeLocation' -or $Property.Name -notmatch '(Location|LocationException|AdaptiveScopes|AdaptiveScopesException|RBACScopes)$') { continue }
            foreach ($Entry in $Property.Value) { if ("$Entry") { $Restricted = $true } }
        }
        if (-not [string]::IsNullOrWhiteSpace($Policy.PolicyConstraints)) {
            $Constraints = try { $Policy.PolicyConstraints | ConvertFrom-Json -ErrorAction Stop } catch { $null }
            if ($null -eq $Constraints) { $Restricted = $true }
            foreach ($Constraint in $Constraints.PSObject.Properties) { foreach ($Entry in $Constraint.Value) { if ("$Entry") { $Restricted = $true } } }
        }
    }

    $Notes = [System.Collections.Generic.List[string]]::new()
    $Extras = [System.Collections.Generic.List[string]]::new()
    $Warnings = [System.Collections.Generic.List[string]]::new()
    $Differences = @()
    $Write = $null
    if ($Policy -and $Policy.Mode -eq 'PendingDeletion') {
        $State = 'PendingDeletion'
        $Notes.Add("Nothing was written: label policy '$Name' is being deleted. Try again after it disappears.")
        $Differences = @('Policy')
    } elseif ($Restricted) {
        $State = 'ScopeDiffers'
        $Notes.Add("Nothing was written: label policy '$Name' publishes to a restricted audience (named users or groups, exclusions, administrative units or adaptive scopes) and the template is for all users. Review the policy's audience in Purview, or deploy a template without ExchangeLocation.")
        $Differences = @('Scope')
    } elseif (-not $Policy -and -not $AllUsers) {
        $State = 'Missing'
        $Notes.Add("Nothing was written: label policy '$Name' does not exist and the template holds no audience to create it with. Add `"ExchangeLocation`": [`"All`"] to the template or create the policy in Purview.")
        $Differences = @('Policy')
    } elseif ($Missing.Count -gt 0) {
        $State = 'LabelsMissing'
        $Notes.Add("Nothing was written: labels $(@(foreach ($Path in $Missing) { "'$Path'" }) -join ', ') do not exist yet or are being deleted. Deploy those labels first.")
        $Differences = @('Labels')
    } else {
        if ($Resolved.Count -eq 0) { throw [System.ArgumentException]::new("Nothing was written: the template names only label groups ($(@($Groups.Values) -join ', ')). Name the sublabels to publish.") }
        $Words = @{
            'mandatory'                           = 'mandatory labelling'
            'mandatory=true'                      = 'users must label documents and emails'
            'mandatory=false'                     = 'users do not have to label documents and emails'
            'disablemandatoryinoutlook'           = 'the email exemption from mandatory labelling'
            'disablemandatoryinoutlook=true'      = 'emails exempt from mandatory labelling'
            'disablemandatoryinoutlook=false'     = 'emails not exempt from mandatory labelling'
            'defaultlabelid'                      = 'a default label for documents'
            'defaultlabelid='                     = 'default label for documents set to {0}'
            'outlookdefaultlabel'                 = 'a default label for emails'
            'outlookdefaultlabel='                = 'default label for emails set to {0}'
            'outlookdefaultlabel=None'            = 'no default label for emails'
            'requiredowngradejustification'       = 'a reason required to remove or lower a label'
            'requiredowngradejustification=true'  = 'users must give a reason to remove or lower a label'
            'requiredowngradejustification=false' = 'users need no reason to remove or lower a label'
            'teamworkmandatory'                   = 'mandatory labelling for meetings'
            'teamworkmandatory=true'              = 'users must label meetings'
            'teamworkmandatory=false'             = 'users do not have to label meetings'
            'teamworkdefaultlabelid'              = 'a default label for meetings'
            'teamworkdefaultlabelid='             = 'default label for meetings set to {0}'
            'powerbimandatory'                    = 'mandatory labelling for Power BI'
            'powerbimandatory=true'               = 'users must label Power BI content'
            'powerbimandatory=false'              = 'users do not have to label Power BI content'
            'powerbidefaultlabelid'               = 'a default label for Power BI content'
            'powerbidefaultlabelid='              = 'default label for Power BI content set to {0}'
            'attachmentaction'                    = 'labels taken from email attachments'
            'attachmentaction=Automatic'          = 'emails take the label of their attachments automatically'
            'attachmentaction=Recommended'        = 'users are prompted to give emails the label of their attachments'
            'enableaudit'                         = 'auditing of label activity'
            'enableaudit=true'                    = 'label activity sent to auditing'
            'enableaudit=false'                   = 'label activity not sent to auditing'
            'enablerevokeguisupport'              = 'the Track and Revoke button'
            'enablerevokeguisupport=true'         = 'Track and Revoke button shown in Office apps'
            'enablerevokeguisupport=false'        = 'Track and Revoke button removed from Office apps'
            'disableshowsensitivecontent'         = 'highlighting of sensitive content'
            'disableshowsensitivecontent=true'    = 'sensitive content no longer highlighted in Office apps'
            'disableshowsensitivecontent=false'   = 'sensitive content highlighted in Office apps'
            'hidebarbydefault'                    = 'the label name on the sensitivity bar'
            'hidebarbydefault=true'               = 'label name hidden on the sensitivity bar'
            'hidebarbydefault=false'              = 'label name shown on the sensitivity bar'
        }
        $Desired = [ordered]@{}
        $Said = [ordered]@{}
        foreach ($Key in $Stated.Keys) {
            $Value = $Stated[$Key]
            if ($Value -is [string]) {
                $Desired[$Key] = $Value
                $Shown = $Value
            } else {
                $Target = $null
                foreach ($Entry in $Resolved.Values) { if ($Entry.Reference -eq $Value) { $Target = $Entry; break } }
                if (-not $Target) { throw [System.ArgumentException]::new("Nothing was written: the setting $Key names label group '$($Value.DisplayName)', which cannot be a default label.") }
                $Desired[$Key] = "$($Target.Label.Guid)"
                $Shown = $Target.Path
            }
            $Said[$Key] = if ($Words.ContainsKey("$Key=$($Desired[$Key])")) { $Words["$Key=$($Desired[$Key])"] } elseif ($Words.ContainsKey("$Key=")) { $Words["$Key="] -f $Shown } else { "$Key to $Shown" }
        }

        $Current = @{}
        $Held = [System.Collections.Generic.List[object]]::new()
        if (-not $Policy) {
            $State = 'Missing'
            $Params = [ordered]@{ Name = $Name; Labels = @(foreach ($Entry in $Resolved.Values) { [string]$Entry.Label.Name }); ExchangeLocation = 'All' }
            if (-not [string]::IsNullOrWhiteSpace($Template.Comment)) { $Params['Comment'] = [string]$Template.Comment }
            if ($Desired.Count -gt 0) { $Params['AdvancedSettings'] = $Desired }
            foreach ($Entry in $Resolved.Values) { $Held.Add($Entry.Label) }
            $Settings = if ($Said.Count -gt 0) { "; $(@($Said.Values) -join ', ')" }
            $Write = @{ Cmdlet = 'New-LabelPolicy'; Params = $Params; Summary = "Created label policy '$Name' for all users with labels $(@($Resolved.Values.Path) -join ', ')$Settings. Users get the labels within 24 hours." }
            $Differences = @('Policy')
        } else {
            if (-not $Policy.Guid) { throw "Cannot read label policy '$Name': the policy row has no Guid." }
            $Published = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
            foreach ($Entry in $Policy.Labels) {
                if (-not $Entry) { continue }
                $Label = $LabelsByGuid["$Entry"]
                if (-not $Label) { foreach ($Candidate in $Labels) { if ($Candidate.Name -eq $Entry) { $Label = $Candidate; break } } }
                if (-not $Label) { $Extras.Add("$Entry"); continue }
                if ($GroupIds.Contains("$($Label.Guid)")) { continue }
                $null = $Published.Add("$($Label.Guid)")
                $Held.Add($Label)
                if ($Resolved.Contains("$($Label.Guid)")) { continue }
                $Parent = if ($Label.ParentId) { $LabelsByGuid["$($Label.ParentId)"] }
                $Extras.Add($(if ($Parent) { "$($Parent.DisplayName) / $($Label.DisplayName)" } else { "$($Label.DisplayName)" }))
            }
            foreach ($Setting in $Policy.Settings) {
                if ($null -eq $Setting) { continue }
                if ($Setting -isnot [string] -and $null -ne $Setting.PSObject.Properties['Key']) {
                    $Key = "$($Setting.Key)".Trim()
                    $Value = "$($Setting.Value)".Trim()
                } else {
                    $Text = "$Setting".Trim()
                    if ($Text.StartsWith('[') -and $Text.EndsWith(']')) { $Text = $Text.Substring(1, $Text.Length - 2) }
                    $Split = $Text.IndexOf(', ')
                    $Key = if ($Split -lt 0) { $Text.TrimEnd(',').Trim() } else { $Text.Substring(0, $Split).Trim() }
                    $Value = if ($Split -lt 0) { '' } else { $Text.Substring($Split + 2).Trim() }
                }
                if ($Key) { $Current[$Key.ToLowerInvariant()] = $Value }
            }
            $AddLabels = @(foreach ($Entry in $Resolved.Values) { if (-not $Published.Contains("$($Entry.Label.Guid)")) { $Entry } })
            $Changed = [ordered]@{}
            foreach ($Key in $Desired.Keys) { if ($Current[$Key] -ne $Desired[$Key]) { $Changed[$Key] = $Desired[$Key] } }
            $ExtraLabels = @($Extras)
            $ExtraSettings = [System.Collections.Generic.List[string]]::new()
            foreach ($Key in $Current.PSBase.Keys) {
                if ($Desired.Contains($Key)) { continue }
                $Extras.Add("setting $Key")
                $ExtraSettings.Add($(if ($Words.ContainsKey($Key)) { $Words[$Key] } else { "setting $Key" }))
            }
            $Differences = @(if ($AddLabels.Count -gt 0) { 'Labels' }; foreach ($Key in $Changed.Keys) { "AdvancedSettings/$Key" })
            if ($Differences.Count -eq 0) {
                $State = 'InSync'
                $Notes.Add("Label policy '$Name' already has everything the template sets; nothing was written.")
            } else {
                $State = 'Drift'
                $Params = [ordered]@{ Identity = "$($Policy.Guid)" }
                if ($AddLabels.Count -gt 0) { $Params['AddLabels'] = @(foreach ($Entry in $AddLabels) { [string]$Entry.Label.Name }) }
                if ($Changed.Count -gt 0) { $Params['AdvancedSettings'] = $Changed }
                foreach ($Entry in $AddLabels) { $Held.Add($Entry.Label) }
                $Done = @(if ($AddLabels.Count -gt 0) { "added labels $(@($AddLabels.Path) -join ', ')" }; if ($Changed.Count -gt 0) { @(foreach ($Key in $Changed.Keys) { $Said[$Key] }) -join ', ' })
                $Write = @{ Cmdlet = 'Set-LabelPolicy'; Params = $Params; Summary = "Updated label policy '$Name': $($Done -join '; ')." }
            }
            if ($Extras.Count -gt 0) { $Notes.Add("'$Name' also $(@(if ($ExtraLabels.Count -gt 0) { "publishes $($ExtraLabels -join ', ')" }; if ($ExtraSettings.Count -gt 0) { "has $($ExtraSettings -join ', ')" }) -join ' and '); left as they are.") }
        }
        if ($Write) {
            $Notes.Insert(0, $Write.Summary)
            if ($Desired['mandatory'] -eq 'true') {
                $FileLabels = 0
                foreach ($Label in $Held) { if (-not $Label.ContentType -or $Label.ContentType -match 'File') { $FileLabels++ } }
                if ($FileLabels -eq 0) { $Warnings.Add('Every label in this policy is for emails only; with mandatory labelling on, users cannot label documents.') }
                $EmailDefault = if ($Desired.Contains('outlookdefaultlabel')) { $Desired['outlookdefaultlabel'] } else { $Current['outlookdefaultlabel'] }
                $EmailExempt = if ($Desired.Contains('disablemandatoryinoutlook')) { $Desired['disablemandatoryinoutlook'] } else { $Current['disablemandatoryinoutlook'] }
                if ($EmailDefault -in @($null, '', 'None') -and $EmailExempt -ne 'true') { $Warnings.Add('Users must pick a label for every email: the policy has no default label for emails.') }
            }
        }
    }
    $Parents = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($Entry in $Resolved.Values) { if ($Entry.Label.ParentId) { $null = $Parents.Add("$($Entry.Label.ParentId)") } }
    $Unpublished = @(foreach ($Id in $Groups.Keys) { if (-not $Parents.Contains($Id)) { $Groups[$Id] } })
    if ($Unpublished.Count -gt 0) { $Notes.Add("Left out $($Unpublished -join ', '): a label group is published with its sublabels, so name the sublabels in the template.") }

    [pscustomobject]@{
        Name          = $Name
        State         = $State
        Message       = $Notes -join ' '
        Differences   = $Differences
        MissingLabels = @($Missing)
        Extras        = @($Extras)
        Warnings      = @($Warnings)
        Write         = $Write
    }
}
