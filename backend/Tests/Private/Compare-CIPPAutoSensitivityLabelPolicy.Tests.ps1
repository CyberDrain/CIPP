# Pester tests for Compare-CIPPAutoSensitivityLabelPolicy: grading an auto-labeling policy template against a tenant and building the ordered writes

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    Add-Type -Path (Join-Path $RepoRoot 'Shared/CIPPSharp/bin/CIPPSharp.dll') -ErrorAction SilentlyContinue
    $script:HelperFile = Join-Path $RepoRoot 'Modules/CIPPCore/Public/Compare-CIPPAutoSensitivityLabelPolicy.ps1'
    $script:Fixture = Get-Content (Join-Path $RepoRoot 'Tests/Security/Fixtures/AutoLabelDeploy.json') -Raw
    $script:ExoCalls = [System.Collections.Generic.List[string]]::new()
    function New-ExoRequest { param($tenantid, $cmdlet, $cmdParams, [switch]$Compliance) $script:ExoCalls.Add($cmdlet) }
    . $script:HelperFile

    function Copy-Object($Value) { $Value | ConvertTo-Json -Depth 50 | ConvertFrom-Json }
    function Get-Policy($Name) { foreach ($Policy in $script:Policies) { if ($Policy.Name -eq $Name) { return $Policy } } }
    function Get-Rule($Name) { foreach ($Rule in $script:Rules) { if ($Rule.Name -eq $Name) { return $Rule } } }
    function Get-TemplateRule($Template, $Name) { foreach ($Rule in $Template.Rules) { if ($Rule.Name -eq $Name) { return $Rule } } }
    function Invoke-Compare($Template) {
        if ($Template -is [string]) { $Template = $Template | ConvertFrom-Json }
        Compare-CIPPAutoSensitivityLabelPolicy -Template $Template -Labels $script:Labels -Policies $script:Policies -Rules $script:Rules
    }
    # A template for a policy that does not exist yet, with every rule name made new
    function New-MissingTemplate($Name = 'Brand new') {
        $Template = Copy-Object $script:Reads.Templates.Regulated
        $Template.Name = $Name
        foreach ($Rule in $Template.Rules) { $Rule.Name = "$($Rule.Name) new" }
        $Template
    }
    # The condition of one SharePoint rule with the SSN at a chosen confidence level, as a portal or a cmdlet would store it
    function New-Condition($Level = 'Medium', $Extension = $null) {
        $Condition = [ordered]@{ Operator = 'And'; SubConditions = @(
                [ordered]@{ ConditionName = 'ContentContainsSensitiveInformation'; Value = @([ordered]@{ Groups = @([ordered]@{ Name = 'Default'; Operator = 'Or'; Sensitivetypes = @([ordered]@{ Name = 'U.S. Social Security Number (SSN)'; Mincount = 1; Maxcount = -1; Confidencelevel = $Level }) }); Operator = 'And' }) }
            ) }
        if ($Extension) { $Condition.SubConditions += [ordered]@{ ConditionName = 'ContentExtensionMatchesWords'; Value = @($Extension) } }
        [pscustomobject](@{ Version = '1.0'; Condition = $Condition } | ConvertTo-Json -Depth 20 | ConvertFrom-Json)
    }
    # A one-rule SharePoint template for the Regulated policy with the given condition
    function New-OneRuleTemplate($Condition, $RuleName = 'Regulated 4 SSN low-SPO') {
        $Template = Copy-Object $script:Reads.Templates.Regulated
        $Template.Rules = @([pscustomobject]@{ Name = $RuleName; Workload = 'SharePoint'; AdvancedRule = $Condition })
        $Template.PSObject.Properties.Remove('OneDriveLocation')
        $Template
    }
    function Set-TenantRuleText($RuleName, $Text) { (Get-Rule $RuleName).AdvancedRule = $Text }
    function Get-CmdletName($Result) { @($Result.Writes | ForEach-Object { if ($_.Params.Contains('StartSimulation')) { 'StartSimulation' } else { $_.Cmdlet } }) }
}

Describe 'Compare-CIPPAutoSensitivityLabelPolicy' {
    BeforeEach {
        $script:Reads = $script:Fixture | ConvertFrom-Json
        $script:Labels = $script:Reads.Labels
        $script:Policies = @($script:Reads.Policies)
        $script:Rules = @($script:Reads.Rules)
        $script:ExoCalls.Clear()
    }

    Context 'a template that no tenant can take' {
        It 'throws an ArgumentException for <Case>' -ForEach @(
            @{ Case = 'no name'; Edit = { $_.Name = '' }; Message = '*needs the Name*' }
            @{ Case = 'no Rules'; Edit = { $_.PSObject.Properties.Remove('Rules') }; Message = '*the template needs Rules*' }
            @{ Case = 'Rules that is null'; Edit = { $_.Rules = $null }; Message = '*the template needs Rules*' }
            @{ Case = 'a mode'; Edit = { $_ | Add-Member Mode 'Enable' }; Message = "*A template holds no mode*" }
            @{ Case = 'a field CIPP does not deploy'; Edit = { $_ | Add-Member SharePointLocationException @('x') }; Message = "*holds 'SharePointLocationException'*" }
            @{ Case = 'no label name'; Edit = { $_.ApplySensitivityLabel = [pscustomobject]@{ ParentDisplayName = 'Confidential' } }; Message = '*ApplySensitivityLabel needs the DisplayName*' }
            @{ Case = 'a location that is not All'; Edit = { $_.SharePointLocation = @('https://contoso.sharepoint.com/sites/a') }; Message = '*SharePointLocation must be*' }
            @{ Case = 'the overwrite workloads without OverwriteLabel'; Edit = { $_.PSObject.Properties.Remove('OverwriteLabel') }; Message = '*a template that holds the workloads must hold OverwriteLabel too*' }
            @{ Case = 'OverwriteLabel true without the workloads'; Edit = { $_.OverwriteLabel = $true; $_.PSObject.Properties.Remove('ApplySensitivityLabelOverwriteWorkloads') }; Message = "*the template must also hold ApplySensitivityLabelOverwriteWorkloads 'Exchange'*" }
            @{ Case = 'an overwrite flag that is text'; Edit = { $_.OverwriteLabel = 'false' }; Message = '*OverwriteLabel must be true or false*' }
            @{ Case = 'an unknown overwrite workload'; Edit = { $_.ApplySensitivityLabelOverwriteWorkloads = 'Exchange, Teams' }; Message = "*names 'Teams'*" }
            @{ Case = 'OverwriteLabel true with every workload'; Edit = { $_.OverwriteLabel = $true }; Message = "*OverwriteLabel true replaces labels in email only*" }
            @{ Case = 'OverwriteLabel false with only some workloads'; Edit = { $_.ApplySensitivityLabelOverwriteWorkloads = 'SharePoint, OneDriveForBusiness' }; Message = '*Microsoft refuses any other mix*' }
            @{ Case = 'a rule with no name'; Edit = { $_.Rules[0].Name = '' }; Message = '*each entry in Rules needs a Name*' }
            @{ Case = 'a rule field CIPP does not deploy'; Edit = { $_.Rules[0] | Add-Member ReportSeverityLevel 'High' }; Message = "*holds 'ReportSeverityLevel'*" }
            @{ Case = 'a rule with an unknown workload'; Edit = { $_.Rules[0].Workload = 'Teams' }; Message = '*needs a Workload of Exchange, SharePoint or OneDriveForBusiness*' }
            @{ Case = 'a rule with no condition'; Edit = { $_.Rules[0].AdvancedRule = [pscustomobject]@{ Version = '1.0' } }; Message = '*needs an AdvancedRule object with a Condition*' }
            @{ Case = 'a Disabled that is text'; Edit = { $_.Rules[0] | Add-Member Disabled 'yes' }; Message = '*Disabled on rule*must be true or false*' }
            @{ Case = 'two rules with one name'; Edit = { $_.Rules[1].Name = $_.Rules[0].Name.ToUpperInvariant() }; Message = '*two rules are named*' }
            @{ Case = 'an information type with no name'; Edit = { $_.Rules[0].AdvancedRule.Condition.SubConditions[0].Value[0].Groups[0].Sensitivetypes[0].PSObject.Properties.Remove('Name') }; Message = '*has an information type or classifier with no Name*' }
            @{ Case = 'a classifier with no id'; Edit = { $_.Rules[2].AdvancedRule.Condition.SubConditions[0].Value[0].Groups[0].Sensitivetypes[0].PSObject.Properties.Remove('Id') }; Message = "*uses the trainable classifier 'Healthcare' without its Id*" }
        ) {
            $Template = Copy-Object $script:Reads.Templates.Regulated
            $Template | ForEach-Object $Edit
            { Invoke-Compare $Template } | Should -Throw -ExceptionType ([System.ArgumentException]) -ExpectedMessage $Message
        }

        It 'checks the template before anything about the tenant' {
            $Template = Copy-Object $script:Reads.Templates.Regulated
            $Template | Add-Member Mode 'Enable'
            $script:Labels = @()
            { Invoke-Compare $Template } | Should -Throw -ExceptionType ([System.ArgumentException])
        }

        It 'accepts the three overwrite settings the portal makes, and a template with none' {
            foreach ($Pair in @(@($false, 'Exchange, SharePoint, OneDriveForBusiness'), @($false, 'None'), @($false, ''), @($false, @()), @($false, @('OneDriveForBusiness', 'Exchange', 'SharePoint')))) {
                $Template = Copy-Object $script:Reads.Templates.Regulated
                $Template.OverwriteLabel = $Pair[0]
                $Template.ApplySensitivityLabelOverwriteWorkloads = $Pair[1]
                { Invoke-Compare $Template } | Should -Not -Throw
            }
            $Template = Copy-Object $script:Reads.Templates.Regulated
            $Template.PSObject.Properties.Remove('OverwriteLabel')
            $Template.PSObject.Properties.Remove('ApplySensitivityLabelOverwriteWorkloads')
            { Invoke-Compare $Template } | Should -Not -Throw
            { Invoke-Compare (Copy-Object $script:Reads.Templates.Email) } | Should -Not -Throw
        }

        It 'makes no call to Microsoft' {
            $null = Invoke-Compare (New-MissingTemplate)
            $null = Invoke-Compare $script:Reads.Templates.Regulated
            $script:ExoCalls.Count | Should -Be 0
        }
    }

    Context 'a policy that does not exist yet' {
        It 'creates it in simulation, then each rule in the template''s order, then starts its simulation' {
            $Template = New-MissingTemplate
            $Result = Invoke-Compare $Template
            $Result.State | Should -Be 'Missing'
            @(Get-CmdletName $Result) | Should -Be (@('New-AutoSensitivityLabelPolicy') + @('New-AutoSensitivityLabelRule') * 8 + @('StartSimulation'))
            $Policy = $Result.Writes[0].Params
            $Policy.Name | Should -Be 'Brand new'
            $Policy.Mode | Should -Be 'TestWithoutNotifications'
            $Policy.SharePointLocation | Should -Be 'All'
            $Policy.OneDriveLocation | Should -Be 'All'
            $Policy.Contains('ExchangeLocation') | Should -BeFalse
            $Policy.OverwriteLabel | Should -BeFalse
            $Policy.ApplySensitivityLabelOverwriteWorkloads | Should -Be 'Exchange,SharePoint,OneDriveForBusiness'
            $Policy.Comment | Should -Be 'Simulation first; turn on per tenant after review.'
            @($Result.Writes[1..8].Params.Name) | Should -Be @($Template.Rules.Name)
            $Result.Writes[1].Params.Policy | Should -Be 'Brand new'
            $Result.Writes[1].Params.Workload | Should -Be 'SharePoint'
            $Result.Writes[5].Params.Workload | Should -Be 'OneDriveForBusiness'
            $Result.Writes[-1].Cmdlet | Should -Be 'Set-AutoSensitivityLabelPolicy'
            @($Result.Writes[-1].Params.Keys) | Should -Be @('Identity', 'StartSimulation')
            $Result.Writes[-1].Params.Identity | Should -Be 'Brand new'
            $Result.Writes[-1].Params.StartSimulation | Should -BeTrue
            $Result.Message | Should -BeLike '*and 8 rules. Its simulation was started: review the results once it has finished, then turn the policy on from Auto-labeling Policies.'
        }

        It 'sends the label by its Guid, never its display name: Microsoft refuses a display name that is not the label Name' {
            $Template = New-MissingTemplate
            $Template.ApplySensitivityLabel = [pscustomobject]@{ DisplayName = 'Public' }
            $Result = Invoke-Compare $Template
            $Result.Writes[0].Params.ApplySensitivityLabel | Should -Be 'e0000000-0000-4000-8000-000000000002'
        }

        It 'sends each rule''s condition as compact JSON text that parses back to the template''s condition' {
            $Template = New-MissingTemplate
            $Result = Invoke-Compare $Template
            $Text = $Result.Writes[1].Params.AdvancedRule
            $Text | Should -BeOfType [string]
            $Text | Should -Not -Match '\n|": '
            (($Text | ConvertFrom-Json | ConvertTo-Json -Depth 20 -Compress) -ceq ($Template.Rules[0].AdvancedRule | ConvertTo-Json -Depth 20 -Compress)) | Should -BeTrue
        }

        It 'sends the overwrite pair for email only when the template says so, and leaves the default pair out' {
            $Email = Copy-Object $script:Reads.Templates.Email
            $Email.Name = 'Brand new email'
            $Email.Rules[0].Name = 'Brand new email rule'
            $Result = Invoke-Compare $Email
            $Result.Writes[0].Params.OverwriteLabel | Should -BeTrue
            $Result.Writes[0].Params.ApplySensitivityLabelOverwriteWorkloads | Should -Be 'Exchange'
            $Result.Writes[0].Params.ExchangeLocation | Should -Be 'All'
            $Default = New-MissingTemplate
            $Default.OverwriteLabel = $false
            $Default.ApplySensitivityLabelOverwriteWorkloads = 'None'
            $Result = Invoke-Compare $Default
            $Result.Writes[0].Params.Contains('OverwriteLabel') | Should -BeFalse
            $Result.Writes[0].Params.Contains('ApplySensitivityLabelOverwriteWorkloads') | Should -BeFalse
        }

        It 'creates a disabled rule disabled, and leaves Comment out when the template has none' {
            $Template = New-MissingTemplate
            $Template.PSObject.Properties.Remove('Comment')
            $Template.Rules[0] | Add-Member Disabled $true
            $Result = Invoke-Compare $Template
            $Result.Writes[1].Params.Disabled | Should -BeTrue
            $Result.Writes[2].Params.Contains('Disabled') | Should -BeFalse
            $Result.Writes[0].Params.Contains('Comment') | Should -BeFalse
        }

        It 'creates nothing when the template holds no location for a workload its rules use, and says it can only update' {
            $Template = New-MissingTemplate
            $Template.PSObject.Properties.Remove('OneDriveLocation')
            $Result = Invoke-Compare $Template
            $Result.State | Should -Be 'Missing'
            $Result.Writes | Should -BeNullOrEmpty
            $Result.Message | Should -Be "Nothing was written: auto-labeling policy 'Brand new' does not exist, and this template can update a policy named 'Brand new' but cannot create one, because it holds no location for OneDrive. Add `"OneDriveLocation`": [`"All`"] to the template, or create the policy in Purview."
        }

        It 'creates nothing when the template holds no location at all' {
            $Template = New-MissingTemplate
            $Template.PSObject.Properties.Remove('OneDriveLocation')
            $Template.PSObject.Properties.Remove('SharePointLocation')
            $Template.Rules = @()
            $Result = Invoke-Compare $Template
            $Result.Writes | Should -BeNullOrEmpty
            $Result.Message | Should -BeLike '*because it holds no location.*'
        }

        It 'warns about a trainable classifier that Microsoft will not check' {
            $Result = Invoke-Compare (New-MissingTemplate)
            @($Result.Warnings) | Should -Be @(
                "Rule 'Regulated 3 classifier-SPO new' uses the trainable classifier 'Healthcare'. Microsoft does not check a classifier on write, so the tenant needs it before the deploy."
                "Rule 'Regulated 3 classifier-ODB new' uses the trainable classifier 'Healthcare'. Microsoft does not check a classifier on write, so the tenant needs it before the deploy.")
        }
    }

    Context 'the label' {
        It 'resolves a sublabel by its parent''s display name and a label group never' {
            $Template = New-MissingTemplate
            $Template.ApplySensitivityLabel = [pscustomobject]@{ DisplayName = 'Highly Restricted'; ParentDisplayName = 'Confidential' }
            (Invoke-Compare $Template).Writes[0].Params.ApplySensitivityLabel | Should -Be 'e0000000-0000-4000-8000-000000000004'
            $Template.ApplySensitivityLabel = [pscustomobject]@{ DisplayName = 'Highly Restricted' }
            (Invoke-Compare $Template).State | Should -Be 'LabelMissing'
            $Template.ApplySensitivityLabel = [pscustomobject]@{ DisplayName = 'Highly Restricted'; ParentDisplayName = 'Public' }
            (Invoke-Compare $Template).State | Should -Be 'LabelMissing'
            $Template.ApplySensitivityLabel = [pscustomobject]@{ DisplayName = 'Confidential' }
            (Invoke-Compare $Template).State | Should -Be 'LabelMissing'
        }

        It 'writes nothing when <Case>, and says to deploy the label first' -ForEach @(
            @{ Case = 'the tenant has no such label'; Label = 'Secret' }
            @{ Case = 'the label is being deleted'; Label = 'Old label' }
            @{ Case = 'the label is a label group'; Label = 'Confidential' }
        ) {
            $Template = Copy-Object $script:Reads.Templates.Regulated
            $Template.ApplySensitivityLabel = [pscustomobject]@{ DisplayName = $Label }
            $Result = Invoke-Compare $Template
            $Result.State | Should -Be 'LabelMissing'
            $Result.Writes | Should -BeNullOrEmpty
            $Result.Message | Should -Be "Nothing was written: the label '$Label' does not exist in this tenant, is a label group or is being deleted. Deploy the label first."
        }

        It 'tells the technician when the label name is still a variable' {
            $Template = Copy-Object $script:Reads.Templates.Regulated
            $Template.ApplySensitivityLabel = [pscustomobject]@{ DisplayName = '%RestrictedLabel%' }
            (Invoke-Compare $Template).Message | Should -BeLike '*holds a variable that has no value for this tenant*'
        }

        It 'takes the policy''s label as in sync when it holds the label''s Name or its Guid' {
            $Template = Copy-Object $script:Reads.Templates.Regulated
            $Template.ApplySensitivityLabel = [pscustomobject]@{ DisplayName = 'Public' }
            (Get-Policy 'Regulated data policy').ApplySensitivityLabel = 'defa4170-0d19-0005-0001-bc88714345d2'
            (Invoke-Compare $Template).State | Should -Be 'InSync'
            (Get-Policy 'Regulated data policy').ApplySensitivityLabel = 'E0000000-0000-4000-8000-000000000002'
            (Invoke-Compare $Template).State | Should -Be 'InSync'
        }

        It 'repairs a different label, with the label and the overwrite pair in one policy write' {
            $Template = Copy-Object $script:Reads.Templates.Regulated
            $Template.ApplySensitivityLabel = [pscustomobject]@{ DisplayName = 'Public' }
            $Template.ApplySensitivityLabelOverwriteWorkloads = 'None'
            $Result = Invoke-Compare $Template
            $Result.State | Should -Be 'Drift'
            @(Get-CmdletName $Result) | Should -Be @('Set-AutoSensitivityLabelPolicy', 'StartSimulation')
            $Set = $Result.Writes[0].Params
            $Set.Identity | Should -Be 'Regulated data policy'
            $Set.ApplySensitivityLabel | Should -Be 'e0000000-0000-4000-8000-000000000002'
            $Set.OverwriteLabel | Should -BeFalse
            $Set.ApplySensitivityLabelOverwriteWorkloads | Should -Be 'None'
            @($Result.Differences) | Should -Be @('Label', 'Overwrite')
        }
    }

    Context 'email-only overwrite when the template holds no Exchange location' {
        BeforeEach {
            $script:EmailTemplate = Copy-Object $script:Reads.Templates.Email
            $script:EmailTemplate.PSObject.Properties.Remove('ExchangeLocation')
        }

        It 'updates an existing policy that has an Exchange location: in sync when it already matches' {
            $Result = Invoke-Compare $script:EmailTemplate
            $Result.State | Should -Be 'InSync'
            $Result.Writes | Should -BeNullOrEmpty
        }

        It 'sets the pair on an existing policy that has an Exchange location' {
            (Get-Policy 'Email only policy').OverwriteLabel = $false
            $Result = Invoke-Compare $script:EmailTemplate
            $Result.State | Should -Be 'Drift'
            $Result.Writes[0].Params.OverwriteLabel | Should -BeTrue
            $Result.Writes[0].Params.ApplySensitivityLabelOverwriteWorkloads | Should -Be 'Exchange'
        }

        It 'updates an existing policy whose Exchange location is narrowed by a sender filter, as a capture of it saves' {
            (Get-Policy 'Email only policy').ExchangeSender = @('boss@contoso.com')
            $Result = Invoke-Compare $script:EmailTemplate
            $Result.State | Should -Be 'InSync'
        }

        It 'cannot create a missing policy, and says Microsoft needs an Exchange location for the setting' {
            $Template = New-MissingTemplate
            $Template.OverwriteLabel = $true
            $Template.ApplySensitivityLabelOverwriteWorkloads = 'Exchange'
            $Result = Invoke-Compare $Template
            $Result.State | Should -Be 'Missing'
            $Result.Writes | Should -BeNullOrEmpty
            $Result.Message | Should -BeLike '*can update a policy named*cannot create one, because OverwriteLabel true replaces labels on email and Microsoft needs an Exchange location for it. Add "ExchangeLocation": `["All"`] to the template, or create the policy in Purview.*'
        }

        It 'names a location as an example when the template holds neither a location nor a rule' {
            $Template = New-MissingTemplate
            $Template.PSObject.Properties.Remove('SharePointLocation')
            $Template.PSObject.Properties.Remove('OneDriveLocation')
            $Template.Rules = @()
            (Invoke-Compare $Template).Message | Should -BeLike '*because it holds no location. Add a location, for example "SharePointLocation": `["All"`], to the template, or create the policy in Purview.*'
        }

        It 'refuses an existing policy that has no Exchange location, writing nothing, with Microsoft''s rule in plain words' {
            $Template = Copy-Object $script:Reads.Templates.Regulated
            $Template.OverwriteLabel = $true
            $Template.ApplySensitivityLabelOverwriteWorkloads = 'Exchange'
            $Result = Invoke-Compare $Template
            $Result.State | Should -Be 'ScopeDiffers'
            $Result.Writes | Should -BeNullOrEmpty
            $Result.Message | Should -Be "Nothing was written: the template replaces labels on email only (OverwriteLabel true), and Microsoft refuses that on a policy with no Exchange location, which auto-labeling policy 'Regulated data policy' does not have. Add the Exchange location to the policy in Purview, or deploy a template without the email-only setting."
        }

        It 'still adds the Exchange location first when the template holds it, then sets the pair' {
            $Template = Copy-Object $script:Reads.Templates.Regulated
            $Template.OverwriteLabel = $true
            $Template.ApplySensitivityLabelOverwriteWorkloads = 'Exchange'
            $Template | Add-Member ExchangeLocation @('All')
            $Result = Invoke-Compare $Template
            $Result.State | Should -Be 'Drift'
            @(Get-CmdletName $Result) | Should -Be @('Set-AutoSensitivityLabelPolicy', 'Set-AutoSensitivityLabelPolicy', 'StartSimulation')
            $Result.Writes[0].Params.AddExchangeLocation | Should -Be 'All'
            $Result.Writes[1].Params.OverwriteLabel | Should -BeTrue
        }
    }

    Context 'the default overwrite state' {
        It 'reads OverwriteLabel false with <Form> as Microsoft''s default, in sync with a policy that replaces only automatic labels' -ForEach @(
            @{ Form = 'no workloads field'; Edit = { $_.PSObject.Properties.Remove('ApplySensitivityLabelOverwriteWorkloads') } }
            @{ Form = 'None'; Edit = { $_.ApplySensitivityLabelOverwriteWorkloads = 'None' } }
            @{ Form = 'an empty workloads text'; Edit = { $_.ApplySensitivityLabelOverwriteWorkloads = '' } }
        ) {
            $Template = Copy-Object $script:Reads.Templates.Regulated
            $Template | ForEach-Object $Edit
            (Get-Policy 'Regulated data policy').ApplySensitivityLabelOverwriteWorkloads = 'None'
            $Result = Invoke-Compare $Template
            $Result.State | Should -Be 'InSync'
        }

        It 'sets the default on a policy that replaces more, from OverwriteLabel false alone' {
            $Template = Copy-Object $script:Reads.Templates.Regulated
            $Template.PSObject.Properties.Remove('ApplySensitivityLabelOverwriteWorkloads')
            $Result = Invoke-Compare $Template
            $Result.State | Should -Be 'Drift'
            $Result.Writes[0].Params.OverwriteLabel | Should -BeFalse
            $Result.Writes[0].Params.ApplySensitivityLabelOverwriteWorkloads | Should -Be 'None'
        }

        It 'creates a policy from OverwriteLabel false alone without sending the default pair' {
            $Template = New-MissingTemplate
            $Template.PSObject.Properties.Remove('ApplySensitivityLabelOverwriteWorkloads')
            $Result = Invoke-Compare $Template
            $Result.State | Should -Be 'Missing'
            $Result.Writes[0].Params.Contains('OverwriteLabel') | Should -BeFalse
            $Result.Writes[0].Params.Contains('ApplySensitivityLabelOverwriteWorkloads') | Should -BeFalse
        }
    }

    Context 'the overwrite pair' {
        It 'compares the workloads as a set: order, spacing and an array form are the same setting' {
            $Template = Copy-Object $script:Reads.Templates.Regulated
            $Template.ApplySensitivityLabelOverwriteWorkloads = @('OneDriveForBusiness', 'Exchange', 'SharePoint')
            (Get-Policy 'Regulated data policy').ApplySensitivityLabelOverwriteWorkloads = 'SharePoint,OneDriveForBusiness, Exchange'
            (Invoke-Compare $Template).State | Should -Be 'InSync'
            (Get-Policy 'Regulated data policy').ApplySensitivityLabelOverwriteWorkloads = @('Exchange', 'SharePoint', 'OneDriveForBusiness')
            (Invoke-Compare $Template).State | Should -Be 'InSync'
        }

        It 'reads None as an empty set' {
            $Template = Copy-Object $script:Reads.Templates.Regulated
            $Template.ApplySensitivityLabelOverwriteWorkloads = 'None'
            (Get-Policy 'Regulated data policy').ApplySensitivityLabelOverwriteWorkloads = 'None'
            (Invoke-Compare $Template).State | Should -Be 'InSync'
            (Get-Policy 'Regulated data policy').ApplySensitivityLabelOverwriteWorkloads = ''
            (Invoke-Compare $Template).State | Should -Be 'InSync'
        }

        It 'repairs a missing workload from the set' {
            $Template = Copy-Object $script:Reads.Templates.Regulated
            (Get-Policy 'Regulated data policy').ApplySensitivityLabelOverwriteWorkloads = 'Exchange, SharePoint'
            $Result = Invoke-Compare $Template
            $Result.State | Should -Be 'Drift'
            $Result.Writes[0].Params.ApplySensitivityLabelOverwriteWorkloads | Should -Be 'Exchange,SharePoint,OneDriveForBusiness'
            $Result.Writes[0].Params.OverwriteLabel | Should -BeFalse
            $Result.Writes[0].Params.Contains('ApplySensitivityLabel') | Should -BeFalse
        }

        It 'repairs the flag when the set matches' {
            $Template = Copy-Object $script:Reads.Templates.Email
            (Get-Policy 'Email only policy').OverwriteLabel = $false
            $Result = Invoke-Compare $Template
            $Result.State | Should -Be 'Drift'
            $Result.Writes[0].Params.OverwriteLabel | Should -BeTrue
            $Result.Writes[0].Params.ApplySensitivityLabelOverwriteWorkloads | Should -Be 'Exchange'
        }

        It 'does not grade the setting when the template says nothing about it' {
            $Template = Copy-Object $script:Reads.Templates.Regulated
            $Template.PSObject.Properties.Remove('OverwriteLabel')
            $Template.PSObject.Properties.Remove('ApplySensitivityLabelOverwriteWorkloads')
            (Get-Policy 'Regulated data policy').ApplySensitivityLabelOverwriteWorkloads = 'None'
            (Invoke-Compare $Template).State | Should -Be 'InSync'
        }
    }

    Context 'the round trip with a capture' {
        It 'finds a policy made in the portal in sync with the template captured from it: <Name>' -ForEach @(
            @{ Name = 'Regulated' }
            @{ Name = 'Email' }
        ) {
            $Result = Invoke-Compare $script:Reads.Templates.$Name
            $Result.State | Should -Be 'InSync'
            $Result.Writes | Should -BeNullOrEmpty
            $Result.Differences | Should -BeNullOrEmpty
        }
    }

    Context 'a rule name that another policy holds' {
        It 'writes nothing when a rule of the template belongs to another policy of the tenant' {
            $Template = New-MissingTemplate
            $Template.Rules[0].Name = 'Email rule-EXO'
            $Result = Invoke-Compare $Template
            $Result.State | Should -Be 'RuleNameTaken'
            $Result.Writes | Should -BeNullOrEmpty
            $Result.Message | Should -Be "Nothing was written: the rule name 'Email rule-EXO' already belongs to auto-labeling policy 'Email only policy'. Rule names are unique in a tenant: rename the rule in the template, or remove it from the other policy in Purview."
        }

        It 'stops an existing policy''s repair too, before any write' {
            $Template = Copy-Object $script:Reads.Templates.Regulated
            $Template.Rules[0].Name = 'Email rule-EXO'
            $Template.ApplySensitivityLabelOverwriteWorkloads = 'None'
            $Result = Invoke-Compare $Template
            $Result.State | Should -Be 'RuleNameTaken'
            $Result.Writes | Should -BeNullOrEmpty
        }

        It 'finds the owner by the policy Guid when the row has no policy name' {
            (Get-Rule 'Email rule-EXO').ParentPolicyName = $null
            $Template = New-MissingTemplate
            $Template.Rules[0].Name = 'Email rule-EXO'
            (Invoke-Compare $Template).State | Should -Be 'RuleNameTaken'
        }

        It 'does not stop a policy over its own rules' {
            (Invoke-Compare $script:Reads.Templates.Regulated).State | Should -Be 'InSync'
        }

        It 'writes nothing when the policy holds a rule of that name for another workload' {
            $Template = Copy-Object $script:Reads.Templates.Regulated
            $Template.Rules[0].Workload = 'OneDriveForBusiness'
            $Result = Invoke-Compare $Template
            $Result.State | Should -Be 'RuleNameTaken'
            $Result.Message | Should -BeLike "*rule 'Regulated 1 identifiers-SPO' in this policy covers SharePoint, and the template's covers OneDrive*"
        }
    }

    Context 'a policy that is being deleted' {
        It 'writes nothing' {
            (Get-Policy 'Regulated data policy').Mode = 'PendingDeletion'
            $Result = Invoke-Compare $script:Reads.Templates.Regulated
            $Result.State | Should -Be 'PendingDeletion'
            $Result.Writes | Should -BeNullOrEmpty
            $Result.Message | Should -Be "Nothing was written: auto-labeling policy 'Regulated data policy' is being deleted. Try again after it disappears."
        }
    }

    Context 'a policy that covers less than the template' {
        It 'never widens a policy: <Case> writes nothing at all, not even what else differs' -ForEach @(
            @{ Case = 'named sites'; Edit = { $_.SharePointLocation = @('https://contoso.sharepoint.com/sites/a') } }
            @{ Case = 'two sites'; Edit = { $_.SharePointLocation = @('https://contoso.sharepoint.com/sites/a', 'https://contoso.sharepoint.com/sites/b') } }
            @{ Case = 'an exclusion'; Edit = { $_.OneDriveLocationException = @('someone@contoso.com') } }
            @{ Case = 'an adaptive scope'; Edit = { $_.SharePointLocation = @(); $_.SharePointAdaptiveScopes = @('Finance sites') } }
            @{ Case = 'an administrative unit'; Edit = { $_.PolicyRBACScopes = @('Finance') } }
        ) {
            $Template = Copy-Object $script:Reads.Templates.Regulated
            $Template.ApplySensitivityLabelOverwriteWorkloads = 'None'
            $Template.Rules[0].AdvancedRule = New-Condition 'High'
            Get-Policy 'Regulated data policy' | ForEach-Object $Edit
            $Result = Invoke-Compare $Template
            $Result.State | Should -Be 'ScopeDiffers'
            $Result.Writes | Should -BeNullOrEmpty
            $Result.Message | Should -BeLike "Nothing was written: in auto-labeling policy 'Regulated data policy', *limited to named sites, accounts, exclusions or scopes. CIPP never widens a policy.*"
        }

        It 'leaves a workload narrower than All alone when the template does not hold it' {
            $Template = Copy-Object $script:Reads.Templates.Regulated
            $Template.PSObject.Properties.Remove('OneDriveLocation')
            $Template.Rules = @($Template.Rules | Where-Object { $_.Workload -ne 'OneDriveForBusiness' })
            (Get-Policy 'Regulated data policy').OneDriveLocation = @('someone@contoso.com')
            (Invoke-Compare $Template).State | Should -Be 'InSync'
        }

        It 'writes nothing when the template has rules for a workload it holds no location for and the policy does not cover it' {
            $Template = Copy-Object $script:Reads.Templates.Regulated
            $Template.PSObject.Properties.Remove('OneDriveLocation')
            (Get-Policy 'Regulated data policy').OneDriveLocation = @()
            $Result = Invoke-Compare $Template
            $Result.State | Should -Be 'ScopeDiffers'
            $Result.Writes | Should -BeNullOrEmpty
            $Result.Message | Should -BeLike '*the template has rules for OneDrive but no OneDrive location, and the policy does not cover it*'
        }
    }

    Context 'the additive repair' {
        It 'adds a missing workload with its rules, in that order, then starts a new simulation' {
            (Get-Policy 'Regulated data policy').OneDriveLocation = @()
            $script:Rules = @($script:Rules | Where-Object { $_.Name -notlike '*-ODB' })
            $Result = Invoke-Compare $script:Reads.Templates.Regulated
            $Result.State | Should -Be 'Drift'
            @(Get-CmdletName $Result) | Should -Be (@('Set-AutoSensitivityLabelPolicy') + @('New-AutoSensitivityLabelRule') * 4 + @('StartSimulation'))
            $Result.Writes[0].Params.Identity | Should -Be 'Regulated data policy'
            $Result.Writes[0].Params.AddOneDriveLocation | Should -Be 'All'
            $Result.Writes[0].Params.Count | Should -Be 2
            @($Result.Writes[1..4].Params.Workload | Select-Object -Unique) | Should -Be @('OneDriveForBusiness')
            @($Result.Writes[1..4].Params.Policy | Select-Object -Unique) | Should -Be @('Regulated data policy')
            @($Result.Differences) | Should -Be @('Location/OneDriveForBusiness', 'Rule/Regulated 1 identifiers-ODB', 'Rule/Regulated 2 health-ODB', 'Rule/Regulated 3 classifier-ODB', 'Rule/Regulated 4 SSN low-ODB')
        }

        It 'adds a missing Exchange location' {
            $Template = Copy-Object $script:Reads.Templates.Email
            (Get-Policy 'Email only policy').ExchangeLocation = @()
            $Result = Invoke-Compare $Template
            $Result.Writes[0].Params.AddExchangeLocation | Should -Be 'All'
        }

        It 'adds a missing rule without touching the rules that are there' {
            $script:Rules = @($script:Rules | Where-Object { $_.Name -ne 'Regulated 2 health-SPO' })
            $Result = Invoke-Compare $script:Reads.Templates.Regulated
            @(Get-CmdletName $Result) | Should -Be @('New-AutoSensitivityLabelRule', 'StartSimulation')
            $Result.Writes[0].Params.Name | Should -Be 'Regulated 2 health-SPO'
        }

        It 'replaces the whole condition of a rule whose condition differs with one write, and never a policy write for it' {
            $Template = Copy-Object $script:Reads.Templates.Regulated
            $Template.Rules[3].AdvancedRule = New-Condition 'Medium'
            $Result = Invoke-Compare $Template
            $Result.State | Should -Be 'Drift'
            @(Get-CmdletName $Result) | Should -Be @('Set-AutoSensitivityLabelRule', 'StartSimulation')
            $Set = $Result.Writes[0].Params
            $Set.Identity | Should -Be 'Regulated 4 SSN low-SPO'
            $Set.Keys | Should -Be @('Identity', 'AdvancedRule')
            (($Set.AdvancedRule | ConvertFrom-Json | ConvertTo-Json -Depth 20 -Compress) -ceq ((New-Condition 'Medium') | ConvertTo-Json -Depth 20 -Compress)) | Should -BeTrue
            @($Result.Differences) | Should -Be @('Condition/Regulated 4 SSN low-SPO')
        }

        It 'changes a rule''s Disabled only when the template states it, in the same write as its condition' {
            $Template = Copy-Object $script:Reads.Templates.Regulated
            $Template.Rules[3] | Add-Member Disabled $true
            $Result = Invoke-Compare $Template
            $Result.Writes[0].Params.Keys | Should -Be @('Identity', 'Disabled')
            $Result.Writes[0].Params.Disabled | Should -BeTrue
            $Template.Rules[3].AdvancedRule = New-Condition 'Medium'
            $Result = Invoke-Compare $Template
            @(Get-CmdletName $Result) | Should -Be @('Set-AutoSensitivityLabelRule', 'StartSimulation')
            $Result.Writes[0].Params.Keys | Should -Be @('Identity', 'AdvancedRule', 'Disabled')
            (Get-Rule 'Regulated 4 SSN low-SPO').Disabled = $true
            $Template.Rules[3].AdvancedRule = (Copy-Object $script:Reads.Templates.Regulated).Rules[3].AdvancedRule
            (Invoke-Compare $Template).State | Should -Be 'InSync'
        }

        It 'turns a disabled rule back on only when the template says Disabled false' {
            (Get-Rule 'Regulated 4 SSN low-SPO').Disabled = $true
            (Invoke-Compare $script:Reads.Templates.Regulated).State | Should -Be 'InSync'
            $Template = Copy-Object $script:Reads.Templates.Regulated
            $Template.Rules[3] | Add-Member Disabled $false
            $Result = Invoke-Compare $Template
            $Result.Writes[0].Params.Disabled | Should -BeFalse
        }

        It 'writes in the order of the design: locations, new rules, changed rules, the policy settings, then the simulation' {
            (Get-Policy 'Regulated data policy').OneDriveLocation = @()
            $script:Rules = @($script:Rules | Where-Object { $_.Name -notlike '*-ODB' -and $_.Name -ne 'Regulated 2 health-SPO' })
            $Template = Copy-Object $script:Reads.Templates.Regulated
            $Template.Rules[3].AdvancedRule = New-Condition 'Medium'
            $Template.ApplySensitivityLabel = [pscustomobject]@{ DisplayName = 'Public' }
            $Result = Invoke-Compare $Template
            @(Get-CmdletName $Result) | Should -Be (@('Set-AutoSensitivityLabelPolicy') + @('New-AutoSensitivityLabelRule') * 5 + @('Set-AutoSensitivityLabelRule', 'Set-AutoSensitivityLabelPolicy', 'StartSimulation'))
            $Result.Writes[0].Params.Keys | Should -Contain 'AddOneDriveLocation'
            $Result.Writes[6].Params.Keys | Should -Contain 'AdvancedRule'
            $Result.Writes[7].Params.Keys | Should -Contain 'ApplySensitivityLabel'
        }

        It 'never sends a mode, a priority, a comment or a removal to an existing policy' {
            (Get-Policy 'Regulated data policy').OneDriveLocation = @()
            (Get-Policy 'Regulated data policy').Comment = 'Written by hand'
            (Get-Policy 'Regulated data policy').Priority = 7
            $Template = Copy-Object $script:Reads.Templates.Regulated
            $Template.Comment = 'Something else'
            $Template.ApplySensitivityLabel = [pscustomobject]@{ DisplayName = 'Public' }
            $Result = Invoke-Compare $Template
            foreach ($Write in $Result.Writes) {
                foreach ($Key in 'Mode', 'Priority', 'Comment', 'AutoEnableAfter', 'RemoveSharePointLocation', 'RemoveOneDriveLocation', 'RemoveExchangeLocation') { $Write.Params.Contains($Key) | Should -BeFalse }
            }
        }

        It 'does not grade Comment or Priority' {
            (Get-Policy 'Regulated data policy').Comment = 'Written by hand'
            (Get-Policy 'Regulated data policy').Priority = 7
            (Invoke-Compare $script:Reads.Templates.Regulated).State | Should -Be 'InSync'
        }

        It 'removes nothing the template does not state: it reports an extra rule and an extra workload' {
            $Template = Copy-Object $script:Reads.Templates.Regulated
            $Template.PSObject.Properties.Remove('OneDriveLocation')
            $Template.Rules = @($Template.Rules | Where-Object { $_.Workload -eq 'SharePoint' -and $_.Name -notlike '*SSN low*' })
            $Result = Invoke-Compare $Template
            $Result.State | Should -Be 'InSync'
            $Result.Writes | Should -BeNullOrEmpty
            @($Result.Extras) | Should -Be @('OneDrive location', 'rule Regulated 4 SSN low-SPO', 'rule Regulated 1 identifiers-ODB', 'rule Regulated 2 health-ODB', 'rule Regulated 3 classifier-ODB', 'rule Regulated 4 SSN low-ODB')
            $Result.Message | Should -BeLike "*'Regulated data policy' also has OneDrive location, rule Regulated 4 SSN low-SPO*; left as it is."
        }

        It 'starts no simulation for a policy without rules: <Case>' -ForEach @(
            @{ Case = 'a new policy'; Existing = $false }
            @{ Case = 'an existing policy'; Existing = $true }
        ) {
            $Template = if ($Existing) { Copy-Object $script:Reads.Templates.Regulated } else { New-MissingTemplate }
            $Template.Rules = @()
            $Template.ApplySensitivityLabel = [pscustomobject]@{ DisplayName = 'Public' }
            $script:Rules = @()
            $Result = Invoke-Compare $Template
            @(Get-CmdletName $Result) | Should -Be @($(if ($Existing) { 'Set-AutoSensitivityLabelPolicy' } else { 'New-AutoSensitivityLabelPolicy' }))
            $Result.Message | Should -Not -BeLike '*simulation was started*'
        }

        It 'starts no simulation when nothing else is written' {
            $Result = Invoke-Compare $script:Reads.Templates.Regulated
            $Result.State | Should -Be 'InSync'
            $Result.Writes | Should -BeNullOrEmpty
        }

        It 'puts a plain summary of the update in the message' {
            (Get-Policy 'Regulated data policy').OneDriveLocation = @()
            $script:Rules = @($script:Rules | Where-Object { $_.Name -notlike '*-ODB' })
            $Result = Invoke-Compare $script:Reads.Templates.Regulated
            $Result.Message | Should -Be "Updated auto-labeling policy 'Regulated data policy': added the OneDrive location; added rule 'Regulated 1 identifiers-ODB'; added rule 'Regulated 2 health-ODB'; added rule 'Regulated 3 classifier-ODB'; added rule 'Regulated 4 SSN low-ODB'. A new simulation was started: review the results once it has finished, then turn the policy on from Auto-labeling Policies."
        }
    }

    Context 'comparing a rule''s condition' {
        BeforeAll {
            # The same SSN-at-Medium condition and a never-match extension, as a cmdlet stores a flat rule: lowercase keys, text numbers, a flat list
            $script:FlatText = '{"Version":"1.0","Condition":{"Operator":"And","SubConditions":[{"ConditionName":"ContentContainsSensitiveInformation","Value":[{"id":"a44669fe-0d48-453d-a9b1-2cc83f2cba77","maxconfidence":"100","name":"U.S. Social Security Number (SSN)","maxcount":"-1","minconfidence":"75","classifiertype":"Content","mincount":"1","confidencelevel":"Medium"}]},{"ConditionName":"ContentExtensionMatchesWords","Value":["cippalnevermatch"],"GlobalListIds":null}]}}'
        }

        BeforeEach {
            $script:Template = New-OneRuleTemplate (New-Condition 'Medium' 'cippalnevermatch')
            Set-TenantRuleText 'Regulated 4 SSN low-SPO' $script:FlatText
            $script:Rules = @($script:Rules | Where-Object { $_.Name -notin @('Regulated 1 identifiers-SPO', 'Regulated 2 health-SPO', 'Regulated 3 classifier-SPO') -and $_.Name -notlike '*-ODB' })
        }

        It 'finds a cmdlet-made rule in sync with the same condition written the portal way' {
            $Result = Invoke-Compare $script:Template
            $Result.State | Should -Be 'InSync'
            $Result.Writes | Should -BeNullOrEmpty
        }

        It 'finds a changed confidence level different' {
            $Result = Invoke-Compare (New-OneRuleTemplate (New-Condition 'High' 'cippalnevermatch'))
            $Result.State | Should -Be 'Drift'
            @(Get-CmdletName $Result) | Should -Be @('Set-AutoSensitivityLabelRule', 'StartSimulation')
        }

        It 'ignores the order of the sub-conditions' {
            $Condition = New-Condition 'Medium' 'cippalnevermatch'
            $Condition.Condition.SubConditions = @($Condition.Condition.SubConditions[1], $Condition.Condition.SubConditions[0])
            (Invoke-Compare (New-OneRuleTemplate $Condition)).State | Should -Be 'InSync'
        }

        It 'finds a different extension word different, and ignores the order of the words' {
            $Condition = New-Condition 'Medium' 'cippalnevermatch'
            $Condition.Condition.SubConditions[1].Value = @('other')
            (Invoke-Compare (New-OneRuleTemplate $Condition)).State | Should -Be 'Drift'
            Set-TenantRuleText 'Regulated 4 SSN low-SPO' $script:FlatText.Replace('["cippalnevermatch"]', '["b","a"]')
            $Condition.Condition.SubConditions[1].Value = @('a', 'b')
            (Invoke-Compare (New-OneRuleTemplate $Condition)).State | Should -Be 'InSync'
        }

        It 'finds a condition Microsoft holds that the template lacks different, and replaces it whole' {
            $Result = Invoke-Compare (New-OneRuleTemplate (New-Condition 'Medium'))
            $Result.State | Should -Be 'Drift'
            $Result.Writes[0].Params.AdvancedRule | Should -Not -BeLike '*cippalnevermatch*'
        }

        It 'ignores minconfidence and maxconfidence where a confidence level decides them' {
            $Condition = New-Condition 'Medium' 'cippalnevermatch'
            $Type = $Condition.Condition.SubConditions[0].Value[0].Groups[0].Sensitivetypes[0]
            $Type | Add-Member Minconfidence 60
            $Type | Add-Member Maxconfidence 90
            (Invoke-Compare (New-OneRuleTemplate $Condition)).State | Should -Be 'InSync'
        }

        It 'grades minconfidence and maxconfidence when there is no confidence level' {
            $Condition = New-Condition 'Medium' 'cippalnevermatch'
            $Type = $Condition.Condition.SubConditions[0].Value[0].Groups[0].Sensitivetypes[0]
            $Type.PSObject.Properties.Remove('Confidencelevel')
            $Type | Add-Member Minconfidence 60
            $Type | Add-Member Maxconfidence 100
            (Invoke-Compare (New-OneRuleTemplate $Condition)).State | Should -Be 'Drift'
        }

        It 'treats a missing classifiertype as Content, and compares counts as text' {
            $Condition = New-Condition 'Medium' 'cippalnevermatch'
            $Type = $Condition.Condition.SubConditions[0].Value[0].Groups[0].Sensitivetypes[0]
            $Type | Add-Member Classifiertype 'Content'
            $Type.Mincount = '1'
            $Type.Maxcount = '-1'
            (Invoke-Compare (New-OneRuleTemplate $Condition)).State | Should -Be 'InSync'
            $Type.Mincount = '5'
            (Invoke-Compare (New-OneRuleTemplate $Condition)).State | Should -Be 'Drift'
        }

        It 'reads a missing count as 1 to any' {
            $Condition = New-Condition 'Medium' 'cippalnevermatch'
            $Type = $Condition.Condition.SubConditions[0].Value[0].Groups[0].Sensitivetypes[0]
            $Type.PSObject.Properties.Remove('Mincount')
            $Type.PSObject.Properties.Remove('Maxcount')
            (Invoke-Compare (New-OneRuleTemplate $Condition)).State | Should -Be 'InSync'
        }

        It 'ignores rulePackId and the name of a group' {
            $Text = '{"Version":"1.0","Condition":{"Operator":"And","SubConditions":[{"ConditionName":"ContentContainsSensitiveInformation","Value":[{"groups":[{"name":"G1","operator":"Or","sensitivetypes":[{"name":"U.S. Social Security Number (SSN)","id":"a44669fe-0d48-453d-a9b1-2cc83f2cba77","rulePackId":"00000000-0000-0000-0000-000000000000","mincount":"1","maxcount":"-1","confidencelevel":"Medium"}]}],"operator":"And"}]},{"ConditionName":"ContentExtensionMatchesWords","Value":["cippalnevermatch"]}]}}'
            Set-TenantRuleText 'Regulated 4 SSN low-SPO' $Text
            (Invoke-Compare $script:Template).State | Should -Be 'InSync'
        }

        It 'matches an information type by name, not by id' {
            Set-TenantRuleText 'Regulated 4 SSN low-SPO' $script:FlatText.Replace('"name":"U.S. Social Security Number (SSN)"', '"name":"Credit Card Number"')
            (Invoke-Compare $script:Template).State | Should -Be 'Drift'
            Set-TenantRuleText 'Regulated 4 SSN low-SPO' $script:FlatText.Replace('a44669fe-0d48-453d-a9b1-2cc83f2cba77', '50842eb7-edc8-4019-85dd-5a5c1f2bb085')
            (Invoke-Compare $script:Template).State | Should -Be 'InSync'
        }

        It 'treats the types of a group, the groups of an entry and the order of the entries as sets' {
            $First = '{"Name":"Credit Card Number","Mincount":1,"Maxcount":-1,"Confidencelevel":"High"}'
            $Second = '{"Name":"U.S. Social Security Number (SSN)","Mincount":1,"Maxcount":-1,"Confidencelevel":"Medium"}'
            $Template = New-OneRuleTemplate ('{"Version":"1.0","Condition":{"Operator":"And","SubConditions":[{"ConditionName":"ContentContainsSensitiveInformation","Value":[{"Groups":[{"Name":"A","Operator":"And","Sensitivetypes":[' + $First + ',' + $Second + ']},{"Name":"B","Operator":"Or","Sensitivetypes":[' + $First + ']}],"Operator":"And"}]}]}}' | ConvertFrom-Json)
            $Tenant = '{"Version":"1.0","Condition":{"Operator":"And","SubConditions":[{"ConditionName":"ContentContainsSensitiveInformation","Value":[{"Groups":[{"Name":"B","Operator":"Or","Sensitivetypes":[' + $First + ']},{"Name":"A","Operator":"And","Sensitivetypes":[' + $Second + ',' + $First + ']}],"Operator":"And"}]}]}}'
            Set-TenantRuleText 'Regulated 4 SSN low-SPO' $Tenant
            (Invoke-Compare $Template).State | Should -Be 'InSync'
        }

        It 'finds And and Or different, in a group and between groups' {
            $First = '{"Name":"Credit Card Number","Mincount":1,"Maxcount":-1,"Confidencelevel":"High"}'
            $Second = '{"Name":"U.S. Social Security Number (SSN)","Mincount":1,"Maxcount":-1,"Confidencelevel":"Medium"}'
            $Make = { param($GroupOperator, $EntryOperator) '{"Version":"1.0","Condition":{"Operator":"And","SubConditions":[{"ConditionName":"ContentContainsSensitiveInformation","Value":[{"Groups":[{"Name":"A","Operator":"' + $GroupOperator + '","Sensitivetypes":[' + $First + ',' + $Second + ']},{"Name":"B","Operator":"Or","Sensitivetypes":[' + $First + ']}],"Operator":"' + $EntryOperator + '"}]}]}}' }
            $Template = New-OneRuleTemplate ((& $Make 'And' 'And') | ConvertFrom-Json)
            Set-TenantRuleText 'Regulated 4 SSN low-SPO' (& $Make 'And' 'And')
            (Invoke-Compare $Template).State | Should -Be 'InSync'
            Set-TenantRuleText 'Regulated 4 SSN low-SPO' (& $Make 'Or' 'And')
            (Invoke-Compare $Template).State | Should -Be 'Drift'
            Set-TenantRuleText 'Regulated 4 SSN low-SPO' (& $Make 'And' 'Or')
            (Invoke-Compare $Template).State | Should -Be 'Drift'
        }

        It 'treats a lone Or group as the flat list of its types' {
            $Template = New-OneRuleTemplate (New-Condition 'Medium')
            $Text = '{"Version":"1.0","Condition":{"Operator":"And","SubConditions":[{"ConditionName":"ContentContainsSensitiveInformation","Value":[{"id":"a44669fe-0d48-453d-a9b1-2cc83f2cba77","name":"U.S. Social Security Number (SSN)","mincount":"1","maxcount":"-1","confidencelevel":"Medium"}]}]}}'
            Set-TenantRuleText 'Regulated 4 SSN low-SPO' $Text
            (Invoke-Compare $Template).State | Should -Be 'InSync'
        }

        It 'treats several flat types as the Or group of them' {
            $Condition = New-Condition 'Medium'
            $Types = $Condition.Condition.SubConditions[0].Value[0].Groups[0].Sensitivetypes
            $Condition.Condition.SubConditions[0].Value[0].Groups[0].Sensitivetypes = @($Types[0], [pscustomobject]@{ Name = 'Credit Card Number'; Mincount = 1; Maxcount = -1; Confidencelevel = 'High' })
            $Text = '{"Version":"1.0","Condition":{"Operator":"And","SubConditions":[{"ConditionName":"ContentContainsSensitiveInformation","Value":[{"name":"Credit Card Number","mincount":"1","maxcount":"-1","confidencelevel":"High"},{"name":"U.S. Social Security Number (SSN)","mincount":"1","maxcount":"-1","confidencelevel":"Medium"}]}]}}'
            Set-TenantRuleText 'Regulated 4 SSN low-SPO' $Text
            (Invoke-Compare (New-OneRuleTemplate $Condition)).State | Should -Be 'InSync'
        }

        It 'matches a classifier by id, whatever name Microsoft filled in, and never by name alone' {
            $Template = New-OneRuleTemplate (Copy-Object $script:Reads.Templates.Regulated).Rules[2].AdvancedRule 'Regulated 3 classifier-SPO'
            $script:Rules = @($script:Reads.Rules | Where-Object { $_.Name -eq 'Regulated 3 classifier-SPO' })
            (Invoke-Compare $Template).State | Should -Be 'InSync'
            (Get-Rule 'Regulated 3 classifier-SPO').AdvancedRule = (Get-Rule 'Regulated 3 classifier-SPO').AdvancedRule.Replace('"Name":"Healthcare"', '"Name":"Health care"')
            (Invoke-Compare $Template).State | Should -Be 'InSync'
            (Get-Rule 'Regulated 3 classifier-SPO').AdvancedRule = (Get-Rule 'Regulated 3 classifier-SPO').AdvancedRule.Replace('dcbada08-65bf-4561-b140-25d8fee4d143', 'dcbada08-65bf-4561-b140-25d8fee4d144')
            (Invoke-Compare $Template).State | Should -Be 'Drift'
        }

        It 'compares any other condition by its name and value' {
            $Condition = New-Condition 'Medium' 'cippalnevermatch'
            $Condition.Condition.SubConditions += [pscustomobject]@{ ConditionName = 'DocumentIsPasswordProtected'; Value = $true }
            $Template = New-OneRuleTemplate $Condition
            Set-TenantRuleText 'Regulated 4 SSN low-SPO' $script:FlatText.Replace('"GlobalListIds":null}', '"GlobalListIds":null},{"ConditionName":"DocumentIsPasswordProtected","Value":true}')
            (Invoke-Compare $Template).State | Should -Be 'InSync'
            Set-TenantRuleText 'Regulated 4 SSN low-SPO' $script:FlatText.Replace('"GlobalListIds":null}', '"GlobalListIds":null},{"ConditionName":"DocumentIsPasswordProtected","Value":false}')
            (Invoke-Compare $Template).State | Should -Be 'Drift'
        }

        It 'compares And, Or and Not between conditions' {
            $Inner = '{"ConditionName":"ContentExtensionMatchesWords","Value":["a"]}'
            $Other = '{"ConditionName":"ContentExtensionMatchesWords","Value":["b"]}'
            $Make = { param($Operator) '{"Version":"1.0","Condition":{"Operator":"And","SubConditions":[{"Operator":"' + $Operator + '","SubConditions":[' + $Inner + ',' + $Other + ']}]}}' }
            $Template = New-OneRuleTemplate ((& $Make 'Or') | ConvertFrom-Json)
            Set-TenantRuleText 'Regulated 4 SSN low-SPO' (& $Make 'Or')
            (Invoke-Compare $Template).State | Should -Be 'InSync'
            Set-TenantRuleText 'Regulated 4 SSN low-SPO' (& $Make 'And')
            (Invoke-Compare $Template).State | Should -Be 'Drift'
            $Not = New-OneRuleTemplate ('{"Version":"1.0","Condition":{"Operator":"Not","SubConditions":[' + $Inner + ']}}' | ConvertFrom-Json)
            Set-TenantRuleText 'Regulated 4 SSN low-SPO' ('{"Version":"1.0","Condition":{"Operator":"And","SubConditions":[' + $Inner + ']}}')
            (Invoke-Compare $Not).State | Should -Be 'Drift'
        }

        It 'repairs a rule whose condition cannot be read, and says so' -ForEach @(
            @{ Text = '{not json' }
            @{ Text = '' }
            @{ Text = $null }
        ) {
            Set-TenantRuleText 'Regulated 4 SSN low-SPO' $Text
            $Result = Invoke-Compare $script:Template
            $Result.State | Should -Be 'Drift'
            $Result.Message | Should -BeLike "*changed the condition of rule 'Regulated 4 SSN low-SPO' (its current condition could not be read)*"
        }
    }

    Context 'a policy that is on or off' {
        It 'writes to a policy that is <Mode> like any other, never sends its mode, and says what that means' -ForEach @(
            @{ Mode = 'Enable'; Note = 'This policy is on: the change applies at once, without a new simulation.' }
            @{ Mode = 'Disable'; Note = 'This policy is off: the change is saved and applies when the policy is turned on.' }
        ) {
            (Get-Policy 'Regulated data policy').Mode = $Mode
            $Template = Copy-Object $script:Reads.Templates.Regulated
            $Template.Rules[3].AdvancedRule = New-Condition 'Medium'
            $Template.ApplySensitivityLabel = [pscustomobject]@{ DisplayName = 'Public' }
            $Template.ApplySensitivityLabelOverwriteWorkloads = 'None'
            $Result = Invoke-Compare $Template
            $Result.State | Should -Be 'Drift'
            @(Get-CmdletName $Result) | Should -Be @('Set-AutoSensitivityLabelRule', 'Set-AutoSensitivityLabelPolicy')
            $Result.Writes[0].Params.Identity | Should -Be 'Regulated 4 SSN low-SPO'
            $Result.Writes[1].Params.Keys | Should -Be @('Identity', 'ApplySensitivityLabel', 'OverwriteLabel', 'ApplySensitivityLabelOverwriteWorkloads')
            foreach ($Write in $Result.Writes) { foreach ($Key in 'Mode', 'StartSimulation', 'AutoEnableAfter') { $Write.Params.Contains($Key) | Should -BeFalse } }
            $Result.Message | Should -BeLike "Updated auto-labeling policy 'Regulated data policy': *. $Note"
            $Result.Message | Should -Not -BeLike '*simulation was started*'
        }

        It 'writes to a policy whose mode is not known, with no note about the mode' {
            (Get-Policy 'Regulated data policy').Mode = $null
            $Template = Copy-Object $script:Reads.Templates.Regulated
            $Template.ApplySensitivityLabelOverwriteWorkloads = 'None'
            $Result = Invoke-Compare $Template
            $Result.State | Should -Be 'Drift'
            $Result.Message | Should -Be "Updated auto-labeling policy 'Regulated data policy': changed which existing labels it replaces."
        }

        It 'still finds a policy that is on in sync when nothing differs' {
            (Get-Policy 'Regulated data policy').Mode = 'Enable'
            $Result = Invoke-Compare $script:Reads.Templates.Regulated
            $Result.State | Should -Be 'InSync'
        }

        It 'writes to a policy in simulation with notifications' {
            (Get-Policy 'Regulated data policy').Mode = 'TestWithNotifications'
            $Template = Copy-Object $script:Reads.Templates.Regulated
            $Template.ApplySensitivityLabelOverwriteWorkloads = 'None'
            $Result = Invoke-Compare $Template
            $Result.State | Should -Be 'Drift'
            $Result.Writes | Should -Not -BeNullOrEmpty
        }
    }

    Context 'a tenant of realistic size' {
        It 'finds the one policy among 100 policies, 400 rules and 50 labels' {
            $Rows = foreach ($Number in 1..100) {
                $Policy = Copy-Object $script:Reads.Policies[0]
                $Policy.Name = "Other policy $Number"
                $Policy.Guid = [guid]::NewGuid().ToString()
                $Policy
            }
            $script:Policies = @($Rows) + @($script:Policies)
            $script:Rules = @(foreach ($Policy in $Rows) {
                    foreach ($Number in 1..4) {
                        $Rule = Copy-Object $script:Reads.Rules[0]
                        $Rule.Name = "$($Policy.Name) rule $Number"
                        $Rule.Policy = $Policy.Guid
                        $Rule.ParentPolicyName = $Policy.Name
                        $Rule
                    }
                }) + @($script:Rules)
            $script:Labels = @(foreach ($Number in 1..50) { [pscustomobject]@{ Name = "Label $Number"; DisplayName = "Label $Number"; Guid = [guid]::NewGuid().ToString(); ParentId = $null; Mode = 'Enforce' } }) + @($script:Labels)
            (Invoke-Compare $script:Reads.Templates.Regulated).State | Should -Be 'InSync'
        }
    }
}
