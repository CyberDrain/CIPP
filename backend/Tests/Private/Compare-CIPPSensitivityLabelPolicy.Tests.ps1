# Pester tests for Compare-CIPPSensitivityLabelPolicy: grading a label policy against a template and building the one additive write

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $script:HelperFile = Join-Path $RepoRoot 'Modules/CIPPCore/Public/Compare-CIPPSensitivityLabelPolicy.ps1'
    $script:Fixture = Get-Content (Join-Path $RepoRoot 'Tests/Security/Fixtures/SensitivityLabelReads.json') -Raw
    $script:ExoCalls = [System.Collections.Generic.List[string]]::new()
    function New-ExoRequest { param($tenantid, $cmdlet, $cmdParams, [switch]$Compliance) $script:ExoCalls.Add($cmdlet) }
    . $script:HelperFile

    function Get-Policy($Name) { foreach ($Policy in $script:Policies) { if ($Policy.Name -eq $Name) { return $Policy } } }
    function Get-Label($DisplayName) { foreach ($Label in $script:Labels) { if ($Label.DisplayName -eq $DisplayName) { return $Label } } }
    function Invoke-Compare($Template) {
        if ($Template -is [string]) { $Template = $Template | ConvertFrom-Json }
        Compare-CIPPSensitivityLabelPolicy -Template $Template -Labels $script:Labels -Policies $script:Policies
    }

    # The Global policy as A1 captures it: labels by display name under their parent, defaults as references.
    $script:GlobalTemplate = @'
{
  "Name": "Global sensitivity label policy",
  "Comment": "Default sensitivity label policy for all users and groups.",
  "Labels": [
    { "DisplayName": "Personal" }, { "DisplayName": "Public" },
    { "DisplayName": "Anyone (unrestricted)", "ParentDisplayName": "General" },
    { "DisplayName": "All Employees (unrestricted)", "ParentDisplayName": "General" },
    { "DisplayName": "Anyone (unrestricted)", "ParentDisplayName": "Confidential" },
    { "DisplayName": "All Employees", "ParentDisplayName": "Confidential" },
    { "DisplayName": "Trusted People", "ParentDisplayName": "Confidential" },
    { "DisplayName": "All Employees", "ParentDisplayName": "Highly Confidential" },
    { "DisplayName": "Specified People", "ParentDisplayName": "Highly Confidential" }
  ],
  "ExchangeLocation": ["All"],
  "AdvancedSettings": {
    "defaultlabelid": { "DisplayName": "All Employees (unrestricted)", "ParentDisplayName": "General" },
    "teamworkmandatory": "false",
    "disablemandatoryinoutlook": "true",
    "teamworkdefaultlabelid": { "DisplayName": "All Employees (unrestricted)", "ParentDisplayName": "General" },
    "requiredowngradejustification": "true",
    "mandatory": "false",
    "powerbimandatory": "false",
    "outlookdefaultlabel": { "DisplayName": "All Employees (unrestricted)", "ParentDisplayName": "General" }
  }
}
'@
    # The demo-user probe as A1 captures it: no audience, so it can only update the policy.
    $script:ProbeTemplate = '{"Name":"CIPPLp Probe","Labels":[{"DisplayName":"CIPPLp B"},{"DisplayName":"CIPPLp Child","ParentDisplayName":"CIPPLp Group"}],"AdvancedSettings":{"outlookdefaultlabel":"None","defaultlabelid":{"DisplayName":"CIPPLp B"}}}'
    $script:NewTemplate = '{"Name":"CIPPLp Copy","Comment":"From CIPP","Labels":[{"DisplayName":"CIPPLp A"},{"DisplayName":"CIPPLp Child","ParentDisplayName":"CIPPLp Group"}],"ExchangeLocation":["All"]}'
}

Describe 'Compare-CIPPSensitivityLabelPolicy' {
    BeforeEach {
        $Reads = $script:Fixture | ConvertFrom-Json
        $script:Labels = $Reads.Labels
        # Get-LabelPolicy's audience fields, empty as on an unrestricted policy (RESULTS-plan-questions Q8 (a))
        $script:Policies = @(foreach ($Row in $Reads.Policies) {
                foreach ($Audience in 'ModernGroupLocationException', 'PolicyRBACScopes', 'ExchangeAdaptiveScopes', 'ExchangeAdaptiveScopesException') { $Row | Add-Member -NotePropertyName $Audience -NotePropertyValue @() -Force }
                $Row | Add-Member -NotePropertyName 'PolicyConstraints' -NotePropertyValue '{"AdministrativeUnit":[]}' -Force
                $Row
            })
        $script:ExoCalls.Clear()
    }
    AfterEach {
        $script:ExoCalls.Count | Should -Be 0 -Because 'the compare never calls Microsoft'
    }

    Context 'round trip' {
        It 'grades a policy InSync against its own captured template: <Case>' -ForEach @(
            @{ Case = 'all users, sublabels sharing display names under different parents, labels read as Guids'; Json = 'GlobalTemplate' }
            @{ Case = 'named audience, a label group Microsoft added, labels read as names'; Json = 'ProbeTemplate' }
        ) {
            $Result = Invoke-Compare (Get-Variable -Scope Script -Name $Json -ValueOnly)
            $Result.State | Should -Be 'InSync'
            $Result.Write | Should -BeNullOrEmpty
            $Result.Message | Should -BeLike "*already has everything the template sets; nothing was written."
        }

        It 'reads Settings only, matching keys and values case-insensitively, splitting at the first comma and space' {
            $Policy = Get-Policy 'CIPPLp Probe'
            $Policy.Settings = @('[OutlookDefaultLabel, none]', [pscustomobject]@{ Key = 'DefaultLabelId'; Value = "$((Get-Label 'CIPPLp B').Guid)".ToUpper() }, '[enableaudit, a, b]')
            $Policy | Add-Member -NotePropertyName 'PolicySettingsBlob' -NotePropertyValue '<settings><setting key="mandatory" value="true" /></settings>'
            $Template = $script:ProbeTemplate | ConvertFrom-Json
            $Template.AdvancedSettings | Add-Member -NotePropertyName 'Mandatory' -NotePropertyValue 'False'
            $Policy.Settings = @($Policy.Settings; '[mandatory, false]')
            $Result = Invoke-Compare $Template
            $Result.State | Should -Be 'InSync'
            $Result.Extras | Should -Be @('setting enableaudit')
        }
    }

    Context 'policy missing' {
        It 'creates the policy for all users in one call with the target tenant''s label names, never the group' {
            $Result = Invoke-Compare $script:NewTemplate
            $Result.State | Should -Be 'Missing'
            $Result.Write.Cmdlet | Should -Be 'New-LabelPolicy'
            $Result.Write.Params.Name | Should -Be 'CIPPLp Copy'
            $Result.Write.Params.Labels | Should -Be @('CIPPLp A', 'CIPPLp Child')
            $Result.Write.Params.ExchangeLocation | Should -Be 'All'
            $Result.Write.Params.Comment | Should -Be 'From CIPP'
            $Result.Write.Params.Contains('AdvancedSettings') | Should -BeFalse
            $Result.Message | Should -Be "Created label policy 'CIPPLp Copy' for all users with labels CIPPLp A, CIPPLp Group / CIPPLp Child. Users get the labels within 24 hours."
        }

        It 'creates with every stated setting, default labels as the target label Guid' {
            $Template = $script:NewTemplate | ConvertFrom-Json
            $Template | Add-Member -NotePropertyName 'AdvancedSettings' -NotePropertyValue ([pscustomobject]@{ defaultlabelid = [pscustomobject]@{ DisplayName = 'CIPPLp Child'; ParentDisplayName = 'CIPPLp Group' }; mandatory = $false })
            $Result = Invoke-Compare $Template
            $Result.Write.Params.AdvancedSettings['defaultlabelid'] | Should -Be (Get-Label 'CIPPLp Child').Guid
            $Result.Write.Params.AdvancedSettings['mandatory'] | Should -Be 'false'
        }

        It 'writes nothing when the template holds no audience to create the policy with' {
            $Template = $script:NewTemplate | ConvertFrom-Json
            $Template.PSObject.Properties.Remove('ExchangeLocation')
            $Result = Invoke-Compare $Template
            $Result.State | Should -Be 'Missing'
            $Result.Write | Should -BeNullOrEmpty
            $Result.Message | Should -BeLike "Nothing was written: label policy 'CIPPLp Copy' does not exist and the template holds no audience*"
        }
    }

    Context 'labels' {
        It 'writes nothing and names the labels that do not exist or are being deleted: <Case>' -ForEach @(
            @{ Case = 'policy missing'; Policy = $null }
            @{ Case = 'policy exists'; Policy = 'CIPPLp Probe' }
        ) {
            (Get-Label 'CIPPLp B').Mode = 'PendingDeletion'
            $Template = $script:NewTemplate | ConvertFrom-Json
            $Template.Labels = @($Template.Labels; [pscustomobject]@{ DisplayName = 'Internal' }; [pscustomobject]@{ DisplayName = 'CIPPLp A'; ParentDisplayName = 'Confidential' }; [pscustomobject]@{ DisplayName = 'CIPPLp B' })
            if ($Policy) {
                $Template.Name = $Policy
                $Template.PSObject.Properties.Remove('ExchangeLocation')
            }
            $Result = Invoke-Compare $Template
            $Result.State | Should -Be 'LabelsMissing'
            $Result.Write | Should -BeNullOrEmpty
            $Result.MissingLabels | Should -Be @('Internal', 'Confidential / CIPPLp A', 'CIPPLp B')
            $Result.Message | Should -Be "Nothing was written: labels 'Internal', 'Confidential / CIPPLp A', 'CIPPLp B' do not exist yet or are being deleted. Deploy those labels first."
        }

        It 'adds only the missing labels to the policy matched by name, by its Guid, in one call' {
            $Template = $script:ProbeTemplate | ConvertFrom-Json
            $Template.Name = 'cipplp PROBE'
            $Template.Labels = @($Template.Labels; [pscustomobject]@{ DisplayName = 'CIPPLp A' }; [pscustomobject]@{ DisplayName = 'All Employees'; ParentDisplayName = 'Highly Confidential' })
            $Result = Invoke-Compare $Template
            $Result.State | Should -Be 'Drift'
            $Result.Write.Cmdlet | Should -Be 'Set-LabelPolicy'
            $Result.Write.Params.Identity | Should -Be '5aaf0c33-bbc5-4b2c-9350-40f624e6888c'
            $Result.Write.Params.AddLabels | Should -Be @('CIPPLp A', 'defa4170-0d19-0005-000a-bc88714345d2')
            @($Result.Write.Params.Keys) | Should -Be @('Identity', 'AddLabels')
            $Result.Differences | Should -Be @('Labels')
            $Result.Message | Should -Be "Updated label policy 'CIPPLp Probe': added labels CIPPLp A, Highly Confidential / All Employees."
        }

        It 'says nothing about a label group named with one of its sublabels, and writes the sublabel only' {
            $Template = $script:ProbeTemplate | ConvertFrom-Json
            $Template.Labels = @([pscustomobject]@{ DisplayName = 'CIPPLp Group' }; $Template.Labels)
            (Get-Policy 'CIPPLp Probe').Labels = @('CIPPLp B')
            $Result = Invoke-Compare $Template
            $Result.Write.Params.AddLabels | Should -Be @('CIPPLp Child')
            $Result.Message | Should -Be "Updated label policy 'CIPPLp Probe': added labels CIPPLp Group / CIPPLp Child."
            (Get-Policy 'CIPPLp Probe').Labels = @('CIPPLp Child', 'CIPPLp B', 'CIPPLp Group')
            (Invoke-Compare $Template).Message | Should -Be "Label policy 'CIPPLp Probe' already has everything the template sets; nothing was written."
        }

        It 'leaves out a label group named without any of its sublabels, never writes it, and says so' {
            $Template = $script:ProbeTemplate | ConvertFrom-Json
            $Template.Labels = @($Template.Labels; [pscustomobject]@{ DisplayName = 'CIPPLp A' }; [pscustomobject]@{ DisplayName = 'Confidential' })
            $Result = Invoke-Compare $Template
            $Result.Write.Params.AddLabels | Should -Be @('CIPPLp A')
            $Result.Message | Should -BeLike '*Left out Confidential: a label group is published with its sublabels, so name the sublabels in the template.'
        }

        It 'refuses a template that names only label groups' {
            { Invoke-Compare '{"Name":"CIPPLp Copy","Labels":[{"DisplayName":"CIPPLp Group"}],"ExchangeLocation":["All"]}' } |
                Should -Throw -ExceptionType ([System.ArgumentException]) -ExpectedMessage '*names only label groups (CIPPLp Group)*'
        }

        It 'grades a policy that publishes more labels InSync and names the extras, never the group Microsoft added' {
            $Template = $script:ProbeTemplate | ConvertFrom-Json
            $Template.Labels = @($Template.Labels | Where-Object DisplayName -EQ 'CIPPLp Child')
            $Template.AdvancedSettings.PSObject.Properties.Remove('defaultlabelid')
            $Result = Invoke-Compare $Template
            $Result.State | Should -Be 'InSync'
            $Result.Extras | Should -Be @('CIPPLp B', 'setting defaultlabelid')
            $Result.Message | Should -BeLike "*'CIPPLp Probe' also publishes CIPPLp B and has a default label for documents; left as they are."
        }
    }

    Context 'settings' {
        It 'sets differing settings together with the missing labels in one call, the default as the target Guid' {
            $Policy = Get-Policy 'CIPPLp Probe'
            $Policy.Labels = @('CIPPLp B')
            $Template = $script:ProbeTemplate | ConvertFrom-Json
            $Template.AdvancedSettings = [pscustomobject]@{
                defaultlabelid      = [pscustomobject]@{ DisplayName = 'CIPPLp Child'; ParentDisplayName = 'CIPPLp Group' }
                outlookdefaultlabel = [pscustomobject]@{ DisplayName = 'CIPPLp B' }
                mandatory           = 'true'
                attachmentaction    = 'Automatic'
            }
            $Result = Invoke-Compare $Template
            $Result.Write.Cmdlet | Should -Be 'Set-LabelPolicy'
            $Result.Write.Params.AddLabels | Should -Be @('CIPPLp Child')
            $Settings = $Result.Write.Params.AdvancedSettings
            $Settings['defaultlabelid'] | Should -Be (Get-Label 'CIPPLp Child').Guid
            $Settings['outlookdefaultlabel'] | Should -Be (Get-Label 'CIPPLp B').Guid
            $Settings['mandatory'] | Should -Be 'true'
            $Settings['attachmentaction'] | Should -Be 'Automatic'
            $Result.Differences | Should -Be @('Labels', 'AdvancedSettings/defaultlabelid', 'AdvancedSettings/outlookdefaultlabel', 'AdvancedSettings/mandatory', 'AdvancedSettings/attachmentaction')
            $Result.Message | Should -BeLike "Updated label policy 'CIPPLp Probe': added labels CIPPLp Group / CIPPLp Child; default label for documents set to CIPPLp Group / CIPPLp Child, default label for emails set to CIPPLp B, users must label documents and emails, emails take the label of their attachments automatically.*"
        }

        It 'sends only the settings that differ, never a setting the template does not state' {
            $Template = $script:GlobalTemplate | ConvertFrom-Json
            $Template.AdvancedSettings.mandatory = 'true'
            $Template.AdvancedSettings.PSObject.Properties.Remove('powerbimandatory')
            $Result = Invoke-Compare $Template
            @($Result.Write.Params.Keys) | Should -Be @('Identity', 'AdvancedSettings')
            @($Result.Write.Params.AdvancedSettings.Keys) | Should -Be @('mandatory')
            $Result.Extras | Should -Be @('setting powerbimandatory')
        }

        It 'describes every setting it writes in plain words' {
            $Template = '{"Name":"CIPPLp Copy","Labels":[{"DisplayName":"CIPPLp A"}],"ExchangeLocation":["All"],"AdvancedSettings":{
                "mandatory":"true","disablemandatoryinoutlook":"false","defaultlabelid":{"DisplayName":"CIPPLp A"},"outlookdefaultlabel":"None",
                "requiredowngradejustification":"false","teamworkmandatory":"TRUE","teamworkdefaultlabelid":{"DisplayName":"CIPPLp A"},
                "powerbimandatory":"false","powerbidefaultlabelid":{"DisplayName":"CIPPLp A"},"attachmentaction":"Recommended","enableaudit":"false",
                "enablerevokeguisupport":"false","disableshowsensitivecontent":"true","hidebarbydefault":"true"}}'
            $Result = Invoke-Compare $Template
            $Result.Message | Should -BeLike ("Created label policy 'CIPPLp Copy' for all users with labels CIPPLp A; users must label documents and emails, " +
                'emails not exempt from mandatory labelling, default label for documents set to CIPPLp A, no default label for emails, ' +
                'users need no reason to remove or lower a label, users must label meetings, default label for meetings set to CIPPLp A, ' +
                'users do not have to label Power BI content, default label for Power BI content set to CIPPLp A, ' +
                'users are prompted to give emails the label of their attachments, label activity not sent to auditing, ' +
                'Track and Revoke button removed from Office apps, sensitive content no longer highlighted in Office apps, ' +
                'label name hidden on the sensitivity bar. Users get the labels within 24 hours.*')
            $Result.Message | Should -Not -Match 'mandatory to|defaultlabelid|[0-9a-f]{8}-[0-9a-f]{4}-'
        }

        It 'names a live setting it does not know by its key' {
            $Policy = Get-Policy 'CIPPLp Probe'
            $Policy.Settings = @($Policy.Settings; '[customurl, https://example.com/help]')
            $Result = Invoke-Compare $script:ProbeTemplate
            $Result.State | Should -Be 'InSync'
            $Result.Extras | Should -Be @('setting customurl')
            $Result.Message | Should -BeLike "*'CIPPLp Probe' also has setting customurl; left as they are."
        }

        It 'resolves sibling sublabels with one display name to the one under the named parent' {
            $Template = $script:GlobalTemplate | ConvertFrom-Json
            $Template.AdvancedSettings.defaultlabelid = [pscustomobject]@{ DisplayName = 'Anyone (unrestricted)'; ParentDisplayName = 'Confidential' }
            $Result = Invoke-Compare $Template
            $Result.Write.Params.AdvancedSettings['defaultlabelid'] | Should -Be 'defa4170-0d19-0005-0006-bc88714345d2'
        }

        It 'refuses a default label that names a label group' {
            $Template = $script:ProbeTemplate | ConvertFrom-Json
            $Template.Labels = @($Template.Labels; [pscustomobject]@{ DisplayName = 'CIPPLp Group' })
            $Template.AdvancedSettings.defaultlabelid = [pscustomobject]@{ DisplayName = 'CIPPLp Group' }
            { Invoke-Compare $Template } | Should -Throw -ExceptionType ([System.ArgumentException]) -ExpectedMessage "*defaultlabelid names label group 'CIPPLp Group'*"
        }

        It 'warns, without refusing, when mandatory labelling is turned on <Case>' -ForEach @(
            @{ Case = 'with only email labels and no default label for emails'; Labels = '[{"DisplayName":"CIPPLp Email"}]'; Extra = $null; Expected = @('Every label in this policy is for emails only; with mandatory labelling on, users cannot label documents.', 'Users must pick a label for every email: the policy has no default label for emails.') }
            @{ Case = 'with a default label for emails'; Labels = '[{"DisplayName":"CIPPLp A"}]'; Extra = @{ outlookdefaultlabel = [pscustomobject]@{ DisplayName = 'CIPPLp A' } }; Expected = @() }
            @{ Case = 'with emails exempt'; Labels = '[{"DisplayName":"CIPPLp A"}]'; Extra = @{ disablemandatoryinoutlook = 'true' }; Expected = @() }
        ) {
            $Template = "{`"Name`":`"CIPPLp Copy`",`"Labels`":$Labels,`"ExchangeLocation`":[`"All`"],`"AdvancedSettings`":{`"mandatory`":`"true`"}}" | ConvertFrom-Json
            if ($Extra) { foreach ($Key in $Extra.Keys) { $Template.AdvancedSettings | Add-Member -NotePropertyName $Key -NotePropertyValue $Extra[$Key] } }
            $Result = Invoke-Compare $Template
            $Result.Write.Cmdlet | Should -Be 'New-LabelPolicy'
            ($Result.Warnings -join ' | ') | Should -Be ($Expected -join ' | ')
        }
    }

    Context 'audience and state' {
        It 'writes nothing at all to a restricted policy from an all-users template: <Case>' -ForEach @(
            @{ Case = 'named users'; Field = 'ExchangeLocation'; Value = @('Demo User') }
            @{ Case = 'all users except one (Q8 c)'; Field = 'ExchangeLocationException'; Value = @('Demo User') }
            @{ Case = 'Microsoft 365 groups'; Field = 'ModernGroupLocation'; Value = @('Sales Team') }
            @{ Case = 'excluded Microsoft 365 groups'; Field = 'ModernGroupLocationException'; Value = @('Sales Team') }
            @{ Case = 'administrative units in PolicyRBACScopes'; Field = 'PolicyRBACScopes'; Value = @('Finance AU') }
            @{ Case = 'administrative units in PolicyConstraints'; Field = 'PolicyConstraints'; Value = '{"AdministrativeUnit":["Finance AU"]}' }
            @{ Case = 'unreadable PolicyConstraints'; Field = 'PolicyConstraints'; Value = 'not json' }
            @{ Case = 'adaptive scopes'; Field = 'ExchangeAdaptiveScopes'; Value = @('Finance scope') }
            @{ Case = 'no audience field read'; Field = 'ExchangeLocation'; Value = $null }
        ) {
            $Policy = Get-Policy 'Global sensitivity label policy'
            $Policy.$Field = $Value
            $Policy.Labels = @('defa4170-0d19-0005-0001-bc88714345d2')
            $Template = $script:GlobalTemplate | ConvertFrom-Json
            $Template.AdvancedSettings.mandatory = 'true'
            $Result = Invoke-Compare $Template
            $Result.State | Should -Be 'ScopeDiffers'
            $Result.Write | Should -BeNullOrEmpty
            $Result.Message | Should -BeLike "Nothing was written: label policy 'Global sensitivity label policy' publishes to a restricted audience*"
        }

        It 'updates a restricted policy from a template without an audience, and never sends a location' {
            $Policy = Get-Policy 'CIPPLp Probe'
            $Policy.ExchangeLocationException = @('Demo User 2')
            $Template = $script:ProbeTemplate | ConvertFrom-Json
            $Template.AdvancedSettings | Add-Member -NotePropertyName 'mandatory' -NotePropertyValue 'true'
            $Result = Invoke-Compare $Template
            $Result.State | Should -Be 'Drift'
            @($Result.Write.Params.Keys).Where({ $_ -match 'Location|Remove' }) | Should -BeNullOrEmpty
        }

        It 'writes nothing to a policy being deleted' {
            (Get-Policy 'CIPPLp Probe').Mode = 'PendingDeletion'
            $Template = $script:ProbeTemplate | ConvertFrom-Json
            $Template.Labels = @($Template.Labels; [pscustomobject]@{ DisplayName = 'CIPPLp A' })
            $Result = Invoke-Compare $Template
            $Result.State | Should -Be 'PendingDeletion'
            $Result.Write | Should -BeNullOrEmpty
        }

        It 'grades and writes a policy that is still distributing' {
            $Policy = Get-Policy 'CIPPLp Probe'
            $Policy.DistributionStatus = 'Pending'
            $Policy.DistributionSyncStatus = 'Pending'
            $Template = $script:ProbeTemplate | ConvertFrom-Json
            $Template.Labels = @($Template.Labels; [pscustomobject]@{ DisplayName = 'CIPPLp A' })
            (Invoke-Compare $Template).Write.Params.AddLabels | Should -Be @('CIPPLp A')
        }

        It 'throws when the matched policy row has no Guid to write to' {
            (Get-Policy 'CIPPLp Probe').Guid = $null
            { Invoke-Compare $script:ProbeTemplate } | Should -Throw "Cannot read label policy 'CIPPLp Probe': the policy row has no Guid."
        }
    }

    Context 'template shape' {
        It 'refuses <Case> before reading anything' -ForEach @(
            @{ Case = 'no Name'; Json = '{"Labels":[{"DisplayName":"CIPPLp A"}]}'; Message = '*needs the Name*' }
            @{ Case = 'no labels'; Json = '{"Name":"P","Labels":[]}'; Message = '*at least one label*' }
            @{ Case = 'a label without a DisplayName'; Json = '{"Name":"P","Labels":["CIPPLp A"]}'; Message = '*needs a DisplayName*' }
            @{ Case = 'an audience field other than ExchangeLocation'; Json = '{"Name":"P","Labels":[{"DisplayName":"CIPPLp A"}],"ExchangeLocation":["All"],"ExchangeLocationException":["Demo User"]}'; Message = "*holds 'ExchangeLocationException'*" }
            @{ Case = 'named users in ExchangeLocation'; Json = '{"Name":"P","Labels":[{"DisplayName":"CIPPLp A"}],"ExchangeLocation":["Demo User"]}'; Message = '*ExchangeLocation must be*' }
            @{ Case = 'a setting outside the fixed list'; Json = '{"Name":"P","Labels":[{"DisplayName":"CIPPLp A"}],"AdvancedSettings":{"customkey":"x"}}'; Message = '*customkey is not one CIPP deploys*' }
            @{ Case = 'a blank setting value'; Json = '{"Name":"P","Labels":[{"DisplayName":"CIPPLp A"}],"AdvancedSettings":{"mandatory":""}}'; Message = '*mandatory must be true or false*' }
            @{ Case = 'a null setting value'; Json = '{"Name":"P","Labels":[{"DisplayName":"CIPPLp A"}],"AdvancedSettings":{"attachmentaction":null}}'; Message = '*attachmentaction must be Automatic or Recommended*' }
            @{ Case = 'a blank default label'; Json = '{"Name":"P","Labels":[{"DisplayName":"CIPPLp A"}],"AdvancedSettings":{"outlookdefaultlabel":" "}}'; Message = "*outlookdefaultlabel must name one of the template's own labels*" }
            @{ Case = 'a default label held as a source Guid'; Json = '{"Name":"P","Labels":[{"DisplayName":"CIPPLp A"}],"AdvancedSettings":{"defaultlabelid":"329a8cc6-8806-40dc-a5c6-8b06d32e7fad"}}'; Message = "*defaultlabelid must name one of the template's own labels*" }
            @{ Case = 'a default label outside the template'; Json = '{"Name":"P","Labels":[{"DisplayName":"CIPPLp A"}],"AdvancedSettings":{"defaultlabelid":{"DisplayName":"CIPPLp B"}}}'; Message = "*defaultlabelid must name one of the template's own labels*" }
            @{ Case = 'None for the document default'; Json = '{"Name":"P","Labels":[{"DisplayName":"CIPPLp A"}],"AdvancedSettings":{"defaultlabelid":"None"}}'; Message = "*defaultlabelid must name one of the template's own labels*" }
        ) {
            { Compare-CIPPSensitivityLabelPolicy -Template ($Json | ConvertFrom-Json) -Labels @() -Policies @() } | Should -Throw -ExceptionType ([System.ArgumentException]) -ExpectedMessage $Message
        }
    }

    It 'contains no call to Exchange or Graph' {
        $Ast = [System.Management.Automation.Language.Parser]::ParseFile($script:HelperFile, [ref]$null, [ref]$null)
        $Commands = $Ast.FindAll({ $args[0] -is [System.Management.Automation.Language.CommandAst] }, $true)
        @(foreach ($Command in $Commands) { if ($Command.GetCommandName() -match '^New-(Exo|Graph)') { $Command.Extent.Text } }) | Should -BeNullOrEmpty
    }
}
