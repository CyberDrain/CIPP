# SensitivityLabelPolicyTemplate: grades one label policy against its template from CIPP's cache and repairs it additively.
# The cache rows are step 1's live Get-Label and Get-LabelPolicy reads, cut to the collector's -Select lists and then to the
# hook's -Fields lists, so a field either list leaves out is missing here too. Microsoft is never read: every Exchange call is
# recorded and none may be a Get- cmdlet.

BeforeAll {
    $script:RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $Baselines = Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public'
    $script:HookFile = Join-Path $Baselines 'PrepareHooks/Get-CIPPBaselineSensitivityLabelPolicyTemplateState.ps1'
    $script:ExecutorFile = Join-Path $Baselines 'Executors/Invoke-CIPPBaselineSensitivityLabelPolicyTemplate.ps1'
    $script:Definition = Get-Content (Join-Path $script:RepoRoot 'Config/BaselineStandards/Templates/SensitivityLabelPolicyTemplate.json') -Raw | ConvertFrom-Json
    $script:Fixture = Get-Content (Join-Path $script:RepoRoot 'Tests/Security/Fixtures/SensitivityLabelReads.json') -Raw
    $Collector = Get-Content (Join-Path $script:RepoRoot 'Modules/CIPPDB/Public/DBCache/Set-CIPPDBCacheExoLabels.ps1') -Raw
    $script:LabelSelect = [regex]::Match($Collector, "'Get-Label' -Compliance -Select '([^']+)'").Groups[1].Value -split ','
    $script:PolicySelect = [regex]::Match($Collector, "'Get-LabelPolicy' -Compliance -Select '([^']+)'").Groups[1].Value -split ','

    $script:ExoCalls = [System.Collections.Generic.List[object]]::new()
    function New-ExoRequest {
        [CmdletBinding()]
        param($tenantid, $cmdlet, $cmdParams, [switch]$Compliance, $useSystemMailbox, [switch]$SkipTextReplacement, $Select)
        $script:ExoCalls.Add([pscustomobject]@{ tenantid = $tenantid; cmdlet = $cmdlet; cmdParams = $cmdParams })
    }
    function New-CIPPDbRequest {
        param($TenantFilter, $Type, $Fields)
        foreach ($Row in @($script:Cache[$Type])) {
            $Kept = [ordered]@{}
            foreach ($Property in $Row.PSObject.Properties) { if (-not $Fields -or $Fields -contains $Property.Name) { $Kept[$Property.Name] = $Property.Value } }
            [pscustomobject]$Kept
        }
    }
    function Get-CIPPDbItem { param($TenantFilter, $Type, [switch]$CountsOnly) $script:Counts[$Type] }
    function Get-CippTable { param($tablename) @{ TableName = $tablename } }
    function Get-CIPPAzDataTableEntity { [CmdletBinding()] param($TableName, $Filter, $Property) if ($TableName -eq 'templates') { $script:TemplateRows } }
    function Get-CIPPBaselineWorkItems { param($TenantFilter) $script:WorkItems }
    function Set-CIPPDBCacheExoLabels { param($TenantFilter) }
    function Write-LogMessage { param($headers, $API, $tenant, $message, $Sev, $LogData) }
    function Get-CippException { param($Exception) [pscustomobject]@{ NormalizedError = "$($Exception.Exception.Message)" } }
    function Set-CippBaselineRunContext { param($RunId) }
    function Get-CIPPBaselineDefinition { param($Name) $script:Definition }
    function ConvertTo-CIPPODataFilterValue { param($Value, $Type) "$Value" }
    function Add-CIPPAzDataTableEntity { param($Entity, [switch]$Force) }
    function Remove-CIPPAzDataTableEntity { param($Entity, [switch]$Force) }
    function Add-CIPPBaselineHistoryEvent { param($TenantFilter, $Standard, $Mode, $TriggeredBy, $Outcome, $Detail, $RunId, $Remediated) }
    function Set-CIPPBaselineResult { param($Result, $Prior, $RunId, $Detail) }
    function Send-CIPPBaselineAlert { param($Result) }
    function Get-CIPPTextReplacement { param($TenantFilter, $Text, [switch]$EscapeForJson) $Text }
    function Get-CIPPTenantCapabilities { param($TenantFilter) $script:Capabilities }
    function Wait-CIPPBaselineCacheReady { param($TenantFilter, $Definition, $RunId) $false }

    foreach ($File in 'Get-CIPPIntuneCompareExclusions', 'Compare-CIPPIntuneObject', 'Compare-CIPPSensitivityLabelPolicy', 'Set-CIPPSensitivityLabelPolicy', 'ConvertTo-CIPPExoHashtable') {
        . (Join-Path $script:RepoRoot "Modules/CIPPCore/Public/$File.ps1")
    }
    foreach ($File in 'Get-CIPPBaselineCommand', 'Get-CIPPBaselineCacheRows', 'Test-CIPPBaselineCacheCollected', 'Expand-CIPPBaselineToken', 'Invoke-CIPPBaselineStandard') {
        . (Join-Path $Baselines "Helpers/$File.ps1")
    }
    . $script:HookFile
    . $script:ExecutorFile

    $script:Tenant = 'contoso.onmicrosoft.com'
    # The Global policy as A1 captures it.
    $script:GlobalTemplate = @'
{
  "Name": "Global sensitivity label policy",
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
    "disablemandatoryinoutlook": "true",
    "requiredowngradejustification": "true",
    "mandatory": "false",
    "outlookdefaultlabel": { "DisplayName": "All Employees (unrestricted)", "ParentDisplayName": "General" }
  }
}
'@
    $script:ProbeTemplate = '{"Name":"CIPPLp Probe","Labels":[{"DisplayName":"CIPPLp B"},{"DisplayName":"CIPPLp Child","ParentDisplayName":"CIPPLp Group"}],"AdvancedSettings":{"outlookdefaultlabel":"None","defaultlabelid":{"DisplayName":"CIPPLp B"}}}'
    $script:NewTemplate = '{"Name":"CIPPLp Copy","Labels":[{"DisplayName":"CIPPLp A"},{"DisplayName":"CIPPLp Child","ParentDisplayName":"CIPPLp Group"}],"ExchangeLocation":["All"]}'

    function Set-Template($RowKey, $Json) {
        $script:TemplateRows = @(@(foreach ($Row in $script:TemplateRows) { if ($Row.RowKey -ne $RowKey) { $Row } }) + @([pscustomobject]@{ PartitionKey = 'SensitivityLabelPolicyTemplate'; RowKey = $RowKey; JSON = $Json }))
    }
    function Get-CachedPolicy($Name) { foreach ($Policy in $script:Cache['ExoLabelPolicies']) { if ($Policy.Name -eq $Name) { return $Policy } } }
    function Get-CachedLabel($DisplayName) { foreach ($Label in $script:Cache['ExoLabels']) { if ($Label.DisplayName -eq $DisplayName) { return $Label } } }
    function Set-Policies($Rows) {
        $script:Cache['ExoLabelPolicies'] = @($Rows)
        $script:Counts['ExoLabelPolicies'] = [pscustomobject]@{ RowKey = 'ExoLabelPolicies-Count'; DataCount = [int64]@($Rows).Count }
    }
    function Invoke-Hook($Reference) {
        Get-CIPPBaselineSensitivityLabelPolicyTemplateState -Item ([pscustomobject]@{ Standard = 'SensitivityLabelPolicyTemplate#1'; Variables = [pscustomobject]@{ sensitivityLabelPolicyTemplate = $Reference } }) -TenantFilter $script:Tenant
    }
    function Invoke-Executor($Prepared) { Invoke-CIPPBaselineSensitivityLabelPolicyTemplate -Remediate $null -TenantFilter $script:Tenant -Current $Prepared.Current }
    # The engine keeps only Expected's properties of Current and compares them.
    function Get-Verdict($Prepared) {
        $Projected = [pscustomobject]@{ nonCompliantLabelPolicies = $Prepared.Current.nonCompliantLabelPolicies }
        @(Compare-CIPPIntuneObject -ReferenceObject $Prepared.Expected -DifferenceObject $Projected | Where-Object { $_ })
    }
    # The policy as Microsoft returns it after the write (RESULTS-plan-questions Q1 to Q3): label names in any order with the
    # group Microsoft adds for a published child, setting keys lowercase, values as sent.
    function Get-PolicyAfterWrite($Call, $Before) {
        $Names = [System.Collections.Generic.List[string]]::new()
        foreach ($Name in @($Before.Labels; $Call.cmdParams.Labels; $Call.cmdParams.AddLabels)) { if ($Name -and -not $Names.Contains("$Name")) { $Names.Add("$Name") } }
        foreach ($Label in $script:Cache['ExoLabels']) {
            if (-not $Label.ParentId -or -not ($Names.Contains($Label.Name) -or $Names.Contains($Label.Guid))) { continue }
            foreach ($Group in $script:Cache['ExoLabels']) { if ($Group.Guid -eq $Label.ParentId -and -not $Names.Contains($Group.Name)) { $Names.Add($Group.Name) } }
        }
        $Settings = [ordered]@{}
        foreach ($Text in @($Before.Settings)) { if ($Text) { $Pair = "$Text".Trim('[', ']') -split ', ', 2; $Settings[$Pair[0]] = $Pair[1] } }
        foreach ($Key in @($Call.cmdParams.AdvancedSettings.Keys)) { if ($Key -ne '@odata.type') { $Settings[$Key.ToLowerInvariant()] = "$($Call.cmdParams.AdvancedSettings[$Key])" } }
        $Row = [pscustomobject]@{
            Name = $Call.cmdParams.Name ?? $Before.Name; Type = 'PublishedSensitivityLabel'; Enabled = $true; Guid = $Before.Guid ?? 'a0a0a0a0-0000-4000-8000-000000000001'; Mode = 'Enforce'
            Labels = @($Names.ToArray()[($Names.Count - 1)..0]); Settings = @(foreach ($Key in @($Settings.Keys)[(@($Settings.Keys).Count - 1)..0]) { "[$Key, $($Settings[$Key])]" })
            ExchangeLocation = @($Before.ExchangeLocation ?? 'All'); ExchangeLocationException = @(); ModernGroupLocation = @(); ModernGroupLocationException = @()
            PolicyRBACScopes = @(); ExchangeAdaptiveScopes = @(); ExchangeAdaptiveScopesException = @()
        }
        $Row | ConvertTo-Json -Depth 10 | ConvertFrom-Json
    }
}

Describe 'Get-CIPPBaselineSensitivityLabelPolicyTemplateState and its executor' {
    BeforeEach {
        $Reads = $script:Fixture | ConvertFrom-Json
        $script:Cache = @{
            ExoLabels        = @(foreach ($Row in $Reads.Labels) { $Row | Select-Object -Property $script:LabelSelect | ConvertTo-Json -Depth 10 | ConvertFrom-Json })
            ExoLabelPolicies = @(foreach ($Row in $Reads.Policies) {
                    # Get-LabelPolicy's audience fields, empty as on an unrestricted policy (RESULTS-plan-questions Q8 (a))
                    foreach ($Audience in 'ModernGroupLocationException', 'PolicyRBACScopes', 'ExchangeAdaptiveScopes', 'ExchangeAdaptiveScopesException') { $Row | Add-Member -NotePropertyName $Audience -NotePropertyValue @() -Force }
                    $Row | Select-Object -Property $script:PolicySelect | ConvertTo-Json -Depth 10 | ConvertFrom-Json
                })
        }
        $script:Counts = @{
            ExoLabels        = [pscustomobject]@{ RowKey = 'ExoLabels-Count'; DataCount = [int64]$script:Cache['ExoLabels'].Count }
            ExoLabelPolicies = [pscustomobject]@{ RowKey = 'ExoLabelPolicies-Count'; DataCount = [int64]$script:Cache['ExoLabelPolicies'].Count }
        }
        $script:TemplateRows = @()
        Set-Template 'tpl-global' $script:GlobalTemplate
        Set-Template 'tpl-probe' $script:ProbeTemplate
        Set-Template 'tpl-new' $script:NewTemplate
        $script:WorkItems = @()
        $script:Capabilities = [pscustomobject]@{ MIP_S_CLP2 = $true }
        $script:ExoCalls.Clear()
        Mock Get-CIPPBaselineWorkItems { $script:WorkItems }
        Mock Set-CIPPDBCacheExoLabels {}
    }
    AfterEach {
        Should -Invoke Set-CIPPDBCacheExoLabels -Times 0 -Exactly -Because 'the prepare hook leaves cache collection to the engine'
        @($script:ExoCalls.Where({ "$($_.cmdlet)" -notin @('New-LabelPolicy', 'Set-LabelPolicy') })).Count | Should -Be 0 -Because 'the standard never reads Microsoft'
    }

    Context 'grading' {
        It 'grades a policy that matches its template compliant, and a forced run writes nothing' {
            $Prepared = Invoke-Hook 'tpl-global'
            (Get-Verdict $Prepared).Count | Should -Be 0
            $Prepared.Current.remediation | Should -BeNullOrEmpty
            (Invoke-Executor $Prepared).Changed | Should -Be $false
            $script:ExoCalls.Count | Should -Be 0
        }

        It 'does not grade labels and settings the policy has beyond the template' {
            Set-Template 'tpl-global' '{"Name":"Global sensitivity label policy","Labels":[{"DisplayName":"Public"}],"ExchangeLocation":["All"],"AdvancedSettings":{"mandatory":"false"}}'
            $Prepared = Invoke-Hook 'tpl-global'
            (Get-Verdict $Prepared).Count | Should -Be 0
            $Prepared.Current.remediation | Should -BeNullOrEmpty
        }

        It 'never sends mandatory labelling the template does not state' {
            (Get-CachedPolicy 'CIPPLp Probe').Settings = @('[outlookdefaultlabel, None]', "[defaultlabelid, $((Get-CachedLabel 'CIPPLp B').Guid)]", '[mandatory, false]')
            $Prepared = Invoke-Hook 'tpl-probe'
            (Get-Verdict $Prepared).Count | Should -Be 0
            $Prepared.Current.remediation | Should -BeNullOrEmpty
        }
    }

    Context 'labels first' {
        It 'names a label that does not exist yet, writes nothing, and publishes it on the run after the label appears' {
            Set-Template 'tpl-new' '{"Name":"CIPPLp Copy","Labels":[{"DisplayName":"CIPPLp Later"}],"ExchangeLocation":["All"]}'
            $Prepared = Invoke-Hook 'tpl-new'
            $Prepared.Current.nonCompliantLabelPolicies[0].State | Should -Be 'LabelsMissing'
            $Prepared.Current.nonCompliantLabelPolicies[0].Reason | Should -BeLike "Nothing was written: labels 'CIPPLp Later' do not exist yet*Deploy those labels first."
            $Prepared.Current.remediation | Should -BeNullOrEmpty
            { Invoke-Executor $Prepared } | Should -Throw "Deploying the label policy template cannot fix this policy. Nothing was written: labels 'CIPPLp Later'*"
            $script:ExoCalls.Count | Should -Be 0

            $script:Cache['ExoLabels'] = @($script:Cache['ExoLabels']) + @([pscustomobject]@{ Name = 'CIPPLp Later'; DisplayName = 'CIPPLp Later'; Guid = 'c0c0c0c0-0000-4000-8000-00000000000c'; ParentId = $null; Mode = 'Enforce' })
            $null = Invoke-Executor (Invoke-Hook 'tpl-new')
            $script:ExoCalls.Count | Should -Be 1
            $script:ExoCalls[0].cmdParams.Labels | Should -Be @('CIPPLp Later')
        }

        It 'counts a label being deleted as missing' {
            (Get-CachedLabel 'CIPPLp A').Mode = 'PendingDeletion'
            (Invoke-Hook 'tpl-new').Current.nonCompliantLabelPolicies[0].State | Should -Be 'LabelsMissing'
        }
    }

    Context 'audience' {
        It 'creates a missing policy for all users from an all-users template, in one call, without the label group' {
            $Prepared = Invoke-Hook 'tpl-new'
            $Prepared.Current.nonCompliantLabelPolicies[0].State | Should -Be 'Missing'
            $null = Invoke-Executor $Prepared
            $script:ExoCalls.Count | Should -Be 1
            $script:ExoCalls[0].cmdlet | Should -Be 'New-LabelPolicy'
            $script:ExoCalls[0].tenantid | Should -Be $script:Tenant
            $script:ExoCalls[0].cmdParams.ExchangeLocation | Should -Be 'All'
            $script:ExoCalls[0].cmdParams.Labels | Should -Be @('CIPPLp A', 'CIPPLp Child')
        }

        It 'reports a missing policy and writes nothing when the template holds no audience' {
            Set-Policies @(foreach ($Policy in $script:Cache['ExoLabelPolicies']) { if ($Policy.Name -ne 'CIPPLp Probe') { $Policy } })
            $Prepared = Invoke-Hook 'tpl-probe'
            $Prepared.Current.nonCompliantLabelPolicies[0].State | Should -Be 'Missing'
            $Prepared.Current.nonCompliantLabelPolicies[0].Reason | Should -BeLike '*holds no audience to create it with*'
            { Invoke-Executor $Prepared } | Should -Throw '*holds no audience*'
            $script:ExoCalls.Count | Should -Be 0
        }

        It 'never writes to a restricted policy from an all-users template: <Field>' -ForEach @(
            @{ Field = 'ExchangeLocation'; Value = @('Demo User') }
            @{ Field = 'ExchangeLocationException'; Value = @('Demo User') }
            @{ Field = 'ModernGroupLocation'; Value = @('Sales') }
            @{ Field = 'ModernGroupLocationException'; Value = @('Sales') }
            @{ Field = 'PolicyRBACScopes'; Value = @('Administrative unit') }
            @{ Field = 'ExchangeAdaptiveScopes'; Value = @('Adaptive scope') }
            @{ Field = 'ExchangeAdaptiveScopesException'; Value = @('Adaptive scope') }
        ) {
            $Policy = Get-CachedPolicy 'Global sensitivity label policy'
            $Policy.$Field = $Value
            $Policy.Settings = @('[mandatory, true]')
            $Prepared = Invoke-Hook 'tpl-global'
            $Prepared.Current.nonCompliantLabelPolicies[0].State | Should -Be 'ScopeDiffers'
            $Prepared.Current.remediation | Should -BeNullOrEmpty
            { Invoke-Executor $Prepared } | Should -Throw '*restricted audience*'
            $script:ExoCalls.Count | Should -Be 0
        }

        It 'repairs a named-user policy from a template without an audience in one call that never names a location' {
            Set-Template 'tpl-probe' '{"Name":"CIPPLp Probe","Labels":[{"DisplayName":"CIPPLp A"},{"DisplayName":"CIPPLp B"}],"AdvancedSettings":{"defaultlabelid":{"DisplayName":"CIPPLp A"},"outlookdefaultlabel":{"DisplayName":"CIPPLp A"},"mandatory":"true"}}'
            $null = Invoke-Executor (Invoke-Hook 'tpl-probe')
            $script:ExoCalls.Count | Should -Be 1
            $Call = $script:ExoCalls[0]
            $Call.cmdlet | Should -Be 'Set-LabelPolicy'
            @($Call.cmdParams.Keys | Sort-Object) | Should -Be @('AddLabels', 'AdvancedSettings', 'Identity')
            $Call.cmdParams.Identity | Should -Be (Get-CachedPolicy 'CIPPLp Probe').Guid
            $Call.cmdParams.AddLabels | Should -Be @('CIPPLp A')
            $Call.cmdParams.AdvancedSettings['mandatory'] | Should -Be 'true'
            $Call.cmdParams.AdvancedSettings['defaultlabelid'] | Should -Be (Get-CachedLabel 'CIPPLp A').Guid
            $Call.cmdParams.AdvancedSettings['outlookdefaultlabel'] | Should -Be (Get-CachedLabel 'CIPPLp A').Guid
        }
    }

    Context 'no write loop' {
        It 'reads compliant on the refreshed cache after creating the policy' {
            Set-Template 'tpl-new' '{"Name":"CIPPLp Copy","Labels":[{"DisplayName":"CIPPLp A"},{"DisplayName":"CIPPLp Child","ParentDisplayName":"CIPPLp Group"}],"ExchangeLocation":["All"],"AdvancedSettings":{"defaultlabelid":{"DisplayName":"CIPPLp A"},"outlookdefaultlabel":{"DisplayName":"CIPPLp Child","ParentDisplayName":"CIPPLp Group"},"mandatory":"true","attachmentaction":"Automatic"}}'
            $null = Invoke-Executor (Invoke-Hook 'tpl-new')
            $script:ExoCalls[0].cmdlet | Should -Be 'New-LabelPolicy'
            Set-Policies @(@($script:Cache['ExoLabelPolicies']) + @(Get-PolicyAfterWrite $script:ExoCalls[0] $null))
            $Prepared = Invoke-Hook 'tpl-new'
            (Get-Verdict $Prepared).Count | Should -Be 0
            $Prepared.Current.remediation | Should -BeNullOrEmpty
        }

        It 'reads compliant on the refreshed cache after repairing drift' {
            $Policy = Get-CachedPolicy 'Global sensitivity label policy'
            $Policy.Labels = @(foreach ($Guid in $Policy.Labels) { if ($Guid -ne (Get-CachedLabel 'Trusted People').Guid) { $Guid } })
            $Policy.Settings = @(foreach ($Setting in $Policy.Settings) { if ($Setting -eq '[mandatory, false]') { '[mandatory, true]' } else { $Setting } })
            $null = Invoke-Executor (Invoke-Hook 'tpl-global')
            $script:ExoCalls[0].cmdParams.AddLabels | Should -Be @('defa4170-0d19-0005-0008-bc88714345d2')
            Set-Policies @(foreach ($Row in $script:Cache['ExoLabelPolicies']) { if ($Row.Name -eq $Policy.Name) { Get-PolicyAfterWrite $script:ExoCalls[0] $Row } else { $Row } })
            $Prepared = Invoke-Hook 'tpl-global'
            (Get-Verdict $Prepared).Count | Should -Be 0
            $Prepared.Current.remediation | Should -BeNullOrEmpty
        }
    }

    Context 'what the cache can and cannot establish' {
        It 'creates a policy only when the policy cache records an explicit zero' {
            Set-Policies @()
            $null = Invoke-Executor (Invoke-Hook 'tpl-new')
            $script:ExoCalls[0].cmdlet | Should -Be 'New-LabelPolicy'
        }

        It 'writes nothing when the policy cache is empty and <Case>' -ForEach @(
            @{ Case = 'was never collected'; Count = $null; Reason = $null }
            @{ Case = 'counts rows it cannot return'; Count = [pscustomobject]@{ RowKey = 'ExoLabelPolicies-Count'; DataCount = [int64]3 }; Reason = '*cannot be read*' }
            @{ Case = 'has a count row without a count'; Count = [pscustomobject]@{ RowKey = 'ExoLabelPolicies-Count' }; Reason = '*cannot be read*' }
        ) {
            $script:Cache['ExoLabelPolicies'] = @()
            $script:Counts['ExoLabelPolicies'] = $Count
            $Prepared = Invoke-Hook 'tpl-new'
            $Prepared.Current | Should -BeNullOrEmpty
            if ($Reason) { $Prepared.NoDataReason | Should -BeLike $Reason } else { $Prepared.NoDataReason | Should -BeNullOrEmpty }
            { Invoke-Executor $Prepared } | Should -Throw 'Nothing was written*'
            $script:ExoCalls.Count | Should -Be 0
        }

        It 'writes nothing from <Type> rows collected before the cache held Guid' -ForEach @(@{ Type = 'ExoLabels' }, @{ Type = 'ExoLabelPolicies' }) {
            $script:Cache[$Type] = @(foreach ($Row in $script:Cache[$Type]) { $Row | Select-Object -Property * -ExcludeProperty Guid })
            $Prepared = Invoke-Hook 'tpl-global'
            $Prepared.Current | Should -BeNullOrEmpty
            $Prepared.NoDataReason | Should -BeLike '*collected before CIPP stored the fields*'
        }

        It 'leaves a label cache that was never collected to the engine' {
            $script:Cache['ExoLabels'] = @()
            $script:Counts['ExoLabels'] = $null
            (Invoke-Hook 'tpl-global').Current | Should -BeNullOrEmpty
        }
    }

    Context 'configuration' {
        It 'reports a <Case> as a configuration error' -ForEach @(
            @{ Case = 'deleted template'; Reference = 'tpl-gone'; Reason = '*no longer exists*' }
            @{ Case = 'blank picker'; Reference = ''; Reason = $null }
            @{ Case = 'template the compare refuses'; Reference = 'tpl-bad'; Reason = '*the setting customurl is not one CIPP deploys.' }
        ) {
            Set-Template 'tpl-bad' '{"Name":"CIPPLp Probe","Labels":[{"DisplayName":"CIPPLp B"}],"AdvancedSettings":{"customurl":"https://contoso.com"}}'
            $Prepared = Invoke-Hook $Reference
            $Prepared.Current | Should -BeNullOrEmpty
            $Prepared.ConfigError | Should -BeTrue
            if ($Reason) { $Prepared.NoDataReason | Should -BeLike $Reason }
        }

        It 'resolves the picker stored as a label and value pair' {
            (Get-Verdict (Invoke-Hook ([pscustomobject]@{ label = 'Global sensitivity label policy'; value = 'tpl-global' }))).Count | Should -Be 0
        }

        It 'reports two templates for one policy in this tenant''s baselines and writes nothing' {
            Set-Template 'tpl-twin' $script:GlobalTemplate.Replace('"mandatory": "false"', '"mandatory": "true"')
            $script:WorkItems = @(
                [pscustomobject]@{ BaseName = 'SensitivityLabelPolicyTemplate'; Variables = [pscustomobject]@{ sensitivityLabelPolicyTemplate = 'tpl-global' } }
                [pscustomobject]@{ BaseName = 'SensitivityLabelPolicyTemplate'; Variables = [pscustomobject]@{ sensitivityLabelPolicyTemplate = [pscustomobject]@{ label = 'Twin'; value = 'tpl-twin' } } }
            )
            foreach ($Reference in 'tpl-global', 'tpl-twin') {
                $Prepared = Invoke-Hook $Reference
                $Prepared.Current | Should -BeNullOrEmpty
                $Prepared.ConfigError | Should -BeTrue
                $Prepared.NoDataReason | Should -BeLike "another label policy template in this tenant's baselines also describes label policy 'Global sensitivity label policy'*"
            }
        }

        It 'grades a template whose namesake is stored but not applied to this tenant, and looks up the baselines only then' {
            (Get-Verdict (Invoke-Hook 'tpl-global')).Count | Should -Be 0
            Should -Invoke Get-CIPPBaselineWorkItems -Times 0 -Exactly
            Set-Template 'tpl-twin' $script:GlobalTemplate
            $script:WorkItems = @([pscustomobject]@{ BaseName = 'SensitivityLabelPolicyTemplate'; Variables = [pscustomobject]@{ sensitivityLabelPolicyTemplate = 'tpl-global' } })
            (Get-Verdict (Invoke-Hook 'tpl-global')).Count | Should -Be 0
            Should -Invoke Get-CIPPBaselineWorkItems -Times 1 -Exactly
        }
    }

    It 'contains no Exchange or Graph call in the hook or the executor' {
        foreach ($File in $script:HookFile, $script:ExecutorFile) {
            $Ast = [System.Management.Automation.Language.Parser]::ParseFile($File, [ref]$null, [ref]$null)
            $Names = @($Ast.FindAll({ param($Node) $Node -is [System.Management.Automation.Language.CommandAst] }, $true) | ForEach-Object { $_.GetCommandName() })
            @($Names -match '^New-(Exo|Graph)|^Compare-CIPPDlp|^Get-CIPPDlp') | Should -BeNullOrEmpty
        }
    }
}

Describe 'SensitivityLabelPolicyTemplate in the baseline engine' {
    BeforeEach {
        $Reads = $script:Fixture | ConvertFrom-Json
        $script:Cache = @{
            ExoLabels        = @(foreach ($Row in $Reads.Labels) { $Row | Select-Object -Property $script:LabelSelect | ConvertTo-Json -Depth 10 | ConvertFrom-Json })
            ExoLabelPolicies = @(foreach ($Row in $Reads.Policies) { $Row | Select-Object -Property $script:PolicySelect | ConvertTo-Json -Depth 10 | ConvertFrom-Json })
        }
        $script:Counts = @{
            ExoLabels        = [pscustomobject]@{ RowKey = 'ExoLabels-Count'; DataCount = [int64]19 }
            ExoLabelPolicies = [pscustomobject]@{ RowKey = 'ExoLabelPolicies-Count'; DataCount = [int64]4 }
        }
        $script:TemplateRows = @()
        Set-Template 'tpl-probe' $script:ProbeTemplate
        $script:WorkItems = @()
        $script:Capabilities = [pscustomobject]@{ MIP_S_CLP2 = $true }
        $script:ExoCalls.Clear()
        Mock New-CIPPDbRequest { foreach ($Row in @($script:Cache[$Type])) { $Row } }
        # Drift on the named-user probe: label B and the document default are missing.
        (Get-CachedPolicy 'CIPPLp Probe').Labels = @('CIPPLp Child', 'CIPPLp Group')
        (Get-CachedPolicy 'CIPPLp Probe').Settings = @('[outlookdefaultlabel, None]')
    }

    It 'declares the collector''s licence gate and both caches' {
        $Preset = [regex]::Match((Get-Content (Join-Path $script:RepoRoot 'Modules/CIPPCore/Public/Functions/Test-CIPPStandardLicense.ps1') -Raw), "Compliance\s*=\s*@\(([^)]*)\)").Groups[1].Value
        @($script:Definition.requiredCapabilities) | Should -Be @([regex]::Matches($Preset, "'([^']+)'") | ForEach-Object { $_.Groups[1].Value })
        $script:Definition.read.cacheType | Should -Be 'ExoLabels'
        $script:Definition.read.freshnessType | Should -Be 'ExoLabelPolicies'
        @($script:Definition.read.requiredCaches) | Should -Be @('ExoLabels', 'ExoLabelPolicies')
    }

    It '<Case>' -ForEach @(
        @{ Case = 'reports drift and writes nothing when remediation is off'; Remediate = $false; Force = $false; Template = $null; Outcome = 'Drift'; Writes = 0 }
        @{ Case = 'sends the one repair when remediation is on'; Remediate = $true; Force = $false; Template = $null; Outcome = 'Remediated'; Writes = 1 }
        @{ Case = 'writes nothing on a forced run of a compliant policy'; Remediate = $true; Force = $true; Template = '{"Name":"CIPPLp Probe","Labels":[{"DisplayName":"CIPPLp Child","ParentDisplayName":"CIPPLp Group"}]}'; Outcome = 'Compliant'; Writes = 0 }
        @{ Case = 'reads Error and writes nothing when a template label does not exist, with remediation on'; Remediate = $true; Force = $false; Template = '{"Name":"CIPPLp Probe","Labels":[{"DisplayName":"CIPPLp Later"}]}'; Outcome = 'Error'; Writes = 0 }
    ) {
        if ($Template) { Set-Template 'tpl-probe' $Template }
        $Item = @{ TenantFilter = $script:Tenant; Standard = 'SensitivityLabelPolicyTemplate#1'; BaseName = 'SensitivityLabelPolicyTemplate'; Variables = [pscustomobject]@{ sensitivityLabelPolicyTemplate = 'tpl-probe' }; Tiers = @(); AlertEnabled = $false; RemediateEnabled = $Remediate }
        $Result = Invoke-CIPPBaselineStandard -Item $Item -Mode 'run' -Force:$Force
        $Result.Outcome | Should -Be $Outcome
        $script:ExoCalls.Count | Should -Be $Writes
        if ($Writes) { $script:ExoCalls[0].cmdlet | Should -Be 'Set-LabelPolicy' }
    }

    It 'skips a tenant without a Purview licence without reading the cache' {
        $script:Capabilities = [pscustomobject]@{ EXCHANGE_S_STANDARD = $true }
        $Item = @{ TenantFilter = $script:Tenant; Standard = 'SensitivityLabelPolicyTemplate#1'; BaseName = 'SensitivityLabelPolicyTemplate'; Variables = [pscustomobject]@{ sensitivityLabelPolicyTemplate = 'tpl-probe' }; Tiers = @(); AlertEnabled = $false; RemediateEnabled = $true }
        (Invoke-CIPPBaselineStandard -Item $Item -Mode 'run').Outcome | Should -Be 'Skipped-License'
        Should -Invoke New-CIPPDbRequest -Times 0 -Exactly
        $script:ExoCalls.Count | Should -Be 0
    }
}
