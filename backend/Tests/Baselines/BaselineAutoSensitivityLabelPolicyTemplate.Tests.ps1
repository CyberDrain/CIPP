# AutoSensitivityLabelPolicyTemplate: grades one auto-labeling policy against its template from CIPP's cache and repairs it additively.
# The cache rows are scrubbed real Get-Label, Get-AutoSensitivityLabelPolicy and Get-AutoSensitivityLabelRule reads (the deploy compare's
# fixture), cut to the collectors' -Select lists and then to the hook's -Fields lists, so a field either list leaves out is missing here
# too. Microsoft is never read: every Exchange call is recorded and none may be a Get- cmdlet.

BeforeAll {
    $script:RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    Add-Type -Path (Join-Path $script:RepoRoot 'Shared/CIPPSharp/bin/CIPPSharp.dll') -ErrorAction SilentlyContinue
    $Baselines = Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public'
    $script:HookFile = Join-Path $Baselines 'PrepareHooks/Get-CIPPBaselineAutoSensitivityLabelPolicyTemplateState.ps1'
    $script:ExecutorFile = Join-Path $Baselines 'Executors/Invoke-CIPPBaselineAutoSensitivityLabelPolicyTemplate.ps1'
    $script:Definition = Get-Content (Join-Path $script:RepoRoot 'Config/BaselineStandards/Templates/AutoSensitivityLabelPolicyTemplate.json') -Raw | ConvertFrom-Json
    $script:Fixture = Get-Content (Join-Path $script:RepoRoot 'Tests/Security/Fixtures/AutoLabelDeploy.json') -Raw
    $LabelCollector = Get-Content (Join-Path $script:RepoRoot 'Modules/CIPPDB/Public/DBCache/Set-CIPPDBCacheExoLabels.ps1') -Raw
    $AutoCollector = Get-Content (Join-Path $script:RepoRoot 'Modules/CIPPDB/Public/DBCache/Set-CIPPDBCacheExoAutoLabelPolicies.ps1') -Raw
    $script:LabelSelect = [regex]::Match($LabelCollector, "'Get-Label' -Compliance -Select '([^']+)'").Groups[1].Value -split ','
    $script:PolicySelect = [regex]::Match($AutoCollector, "\`$PolicySelect = '([^']+)'").Groups[1].Value -split ','
    $script:RuleSelect = [regex]::Match($AutoCollector, "'Get-AutoSensitivityLabelRule' -Compliance -Select '([^']+)'").Groups[1].Value -split ','

    $script:ExoCalls = [System.Collections.Generic.List[object]]::new()
    $script:Collected = [System.Collections.Generic.List[string]]::new()
    function New-ExoRequest {
        [CmdletBinding()]
        param($tenantid, $cmdlet, $cmdParams, [switch]$Compliance, $useSystemMailbox, [switch]$SkipTextReplacement, $Select)
        $script:ExoCalls.Add([pscustomobject]@{ tenantid = $tenantid; cmdlet = $cmdlet; cmdParams = $cmdParams })
        if ($script:FailOn -and $script:ExoCalls.Count -eq $script:FailOn) { Write-Error 'Microsoft refused the write'; return }
    }
    function New-CIPPDbRequest {
        param($TenantFilter, $Type, $Fields)
        foreach ($Row in @($script:Cache[$Type])) {
            $Kept = [ordered]@{}
            foreach ($Property in $Row.PSObject.Properties) { if (-not $Fields -or $Fields -contains $Property.Name) { $Kept[$Property.Name] = $Property.Value } }
            [pscustomobject]$Kept
        }
    }
    function Get-CIPPDbItem { param($TenantFilter, $Type, [switch]$CountsOnly) if ($null -ne $script:Counts[$Type]) { $script:Counts[$Type] } }
    function Get-CippTable { param($tablename) @{ TableName = $tablename } }
    function Get-CIPPAzDataTableEntity { [CmdletBinding()] param($TableName, $Filter, $Property) if ($TableName -eq 'templates') { foreach ($Row in $script:TemplateRows) { if ($Filter -like "*PartitionKey eq '$($Row.PartitionKey)'*") { $Row } } } }
    function Get-CIPPBaselineWorkItems { param($TenantFilter) $script:WorkItems }
    function Set-CIPPDBCacheExoLabels { param($TenantFilter) $script:Collected.Add('ExoLabels') }
    function Set-CIPPDBCacheExoAutoLabelPolicies { param($TenantFilter) $script:Collected.Add('ExoAutoLabelPolicies'); if ($script:OnCollect) { & $script:OnCollect } }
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
    function Get-CIPPTextReplacement {
        param($TenantFilter, $Text, [switch]$EscapeForJson)
        foreach ($Name in @($script:Variables.Keys)) { $Text = $Text.Replace("%$Name%", [string]$script:Variables[$Name]) }
        $Text
    }
    function Get-CIPPTenantCapabilities { param($TenantFilter) $script:Capabilities }
    function Wait-CIPPBaselineCacheReady { param($TenantFilter, $Definition, $RunId) $false }

    foreach ($File in 'Get-CIPPIntuneCompareExclusions', 'Compare-CIPPIntuneObject', 'Compare-CIPPAutoSensitivityLabelPolicy', 'Set-CIPPAutoSensitivityLabelPolicy') {
        . (Join-Path $script:RepoRoot "Modules/CIPPCore/Public/$File.ps1")
    }
    foreach ($File in 'Get-CIPPBaselineCommand', 'Get-CIPPBaselineCacheRows', 'Test-CIPPBaselineCacheCollected', 'Expand-CIPPBaselineToken', 'Invoke-CIPPBaselineStandard') {
        . (Join-Path $Baselines "Helpers/$File.ps1")
    }
    . $script:HookFile
    . $script:ExecutorFile

    $script:Tenant = 'contoso.onmicrosoft.com'

    function Set-Template($RowKey, $Json) {
        $script:TemplateRows = @(@(foreach ($Row in $script:TemplateRows) { if ($Row.RowKey -ne $RowKey) { $Row } }) + @([pscustomobject]@{ PartitionKey = 'AutoSensitivityLabelPolicyTemplate'; RowKey = $RowKey; JSON = $Json }))
    }
    function Copy-Object($Value) { $Value | ConvertTo-Json -Depth 50 | ConvertFrom-Json }
    function Get-CachedPolicy($Name) { foreach ($Policy in $script:Cache['ExoAutoLabelPolicies']) { if ($Policy.Name -eq $Name) { return $Policy } } }
    function Set-Policies($Rows) {
        $script:Cache['ExoAutoLabelPolicies'] = @($Rows)
        $script:Counts['ExoAutoLabelPolicies'] = [pscustomobject]@{ RowKey = 'ExoAutoLabelPolicies-Count'; DataCount = [int64]@($Rows).Count }
    }
    function Set-Rules($Rows) {
        $script:Cache['ExoAutoLabelRules'] = @($Rows)
        $script:Counts['ExoAutoLabelRules'] = [pscustomobject]@{ RowKey = 'ExoAutoLabelRules-Count'; DataCount = [int64]@($Rows).Count }
    }
    function Remove-CachedRule($Name) { Set-Rules @(foreach ($Row in $script:Cache['ExoAutoLabelRules']) { if ($Row.Name -ne $Name) { $Row } }) }
    function Invoke-Hook($Reference, $PolicyMode) {
        $Variables = [pscustomobject]@{ autoSensitivityLabelPolicyTemplate = $Reference }
        if ($PSBoundParameters.ContainsKey('PolicyMode')) { $Variables | Add-Member -NotePropertyName policyMode -NotePropertyValue $PolicyMode }
        Get-CIPPBaselineAutoSensitivityLabelPolicyTemplateState -Item ([pscustomobject]@{ Standard = 'AutoSensitivityLabelPolicyTemplate#1'; Variables = $Variables }) -TenantFilter $script:Tenant
    }
    function Invoke-Executor($Prepared) { Invoke-CIPPBaselineAutoSensitivityLabelPolicyTemplate -Remediate $null -TenantFilter $script:Tenant -Current $Prepared.Current }
    # The engine keeps only Expected's properties of Current and compares them.
    function Get-Verdict($Prepared) {
        $Projected = [pscustomobject]@{ nonCompliantAutoLabelPolicies = $Prepared.Current.nonCompliantAutoLabelPolicies }
        @(Compare-CIPPIntuneObject -ReferenceObject $Prepared.Expected -DifferenceObject $Projected | Where-Object { $_ })
    }
    # Every write, in order, and the same without the simulation start, which comes once, last
    function Get-Calls($Writes) { @($Writes | ForEach-Object { "$($_.Cmdlet) $((@($_.Params.Keys | Sort-Object) -join ','))" }) }
    function Get-Sent { @($script:ExoCalls | ForEach-Object { "$($_.cmdlet) $((@($_.cmdParams.Keys | Sort-Object) -join ','))" }) }
    function Get-SentCore { @($script:ExoCalls | Where-Object { -not $_.cmdParams.Contains('StartSimulation') } | ForEach-Object { "$($_.cmdlet) $((@($_.cmdParams.Keys | Sort-Object) -join ','))" }) }
    function Assert-RestartLast {
        $Restarts = @($script:ExoCalls | Where-Object { $_.cmdParams.Contains('StartSimulation') })
        $Restarts.Count | Should -Be 1
        $script:ExoCalls[-1].cmdParams.Contains('StartSimulation') | Should -BeTrue
    }
}

Describe 'Get-CIPPBaselineAutoSensitivityLabelPolicyTemplateState and its executor' {
    BeforeEach {
        $Reads = $script:Fixture | ConvertFrom-Json
        $script:Cache = @{
            ExoLabels            = @(foreach ($Row in $Reads.Labels) { $Row | Select-Object -Property $script:LabelSelect | ConvertTo-Json -Depth 10 | ConvertFrom-Json })
            ExoAutoLabelPolicies = @(foreach ($Row in $Reads.Policies) { $Row | Select-Object -Property $script:PolicySelect | ConvertTo-Json -Depth 10 | ConvertFrom-Json })
            ExoAutoLabelRules    = @(foreach ($Row in $Reads.Rules) { $Row | Select-Object -Property $script:RuleSelect | ConvertTo-Json -Depth 20 | ConvertFrom-Json })
        }
        $script:Counts = @{
            ExoLabels            = [pscustomobject]@{ RowKey = 'ExoLabels-Count'; DataCount = [int64]$script:Cache['ExoLabels'].Count }
            ExoAutoLabelPolicies = [pscustomobject]@{ RowKey = 'ExoAutoLabelPolicies-Count'; DataCount = [int64]$script:Cache['ExoAutoLabelPolicies'].Count }
            ExoAutoLabelRules    = [pscustomobject]@{ RowKey = 'ExoAutoLabelRules-Count'; DataCount = [int64]$script:Cache['ExoAutoLabelRules'].Count }
        }
        $script:TemplateRows = @()
        Set-Template 'tpl-regulated' (ConvertTo-Json -Depth 50 $Reads.Templates.Regulated)
        Set-Template 'tpl-email' (ConvertTo-Json -Depth 50 $Reads.Templates.Email)
        $script:Variables = @{ FinanceLabel = 'Confidential - Finance' }
        $script:WorkItems = @()
        $script:Capabilities = [pscustomobject]@{ MIP_S_CLP2 = $true }
        $script:FailOn = 0
        $script:OnCollect = $null
        $script:ExoCalls.Clear()
        $script:Collected.Clear()
        Mock Get-CIPPBaselineWorkItems { $script:WorkItems }
    }
    AfterEach {
        @($script:ExoCalls.Where({ "$($_.cmdlet)" -notin @('New-AutoSensitivityLabelPolicy', 'Set-AutoSensitivityLabelPolicy', 'New-AutoSensitivityLabelRule', 'Set-AutoSensitivityLabelRule') })).Count | Should -Be 0 -Because 'the standard never reads Microsoft'
        foreach ($Call in $script:ExoCalls) { $Call.cmdParams['Mode'] | Should -BeIn @($null, 'TestWithoutNotifications') -Because 'the standard never turns a policy on' }
    }

    Context 'grading' {
        It 'grades a policy that matches its template compliant, and a forced run writes nothing' {
            $Prepared = Invoke-Hook 'tpl-regulated'
            (Get-Verdict $Prepared).Count | Should -Be 0
            $Prepared.Current.remediation | Should -BeNullOrEmpty
            (Invoke-Executor $Prepared).Changed | Should -Be $false
            $script:ExoCalls.Count | Should -Be 0
        }

        It 'does not grade rules and settings the policy has beyond the template' {
            $Template = Copy-Object ($script:Fixture | ConvertFrom-Json).Templates.Regulated
            $Template.Rules = @($Template.Rules[0], $Template.Rules[1])
            $Template.PSObject.Properties.Remove('OneDriveLocation')
            Set-Template 'tpl-regulated' (ConvertTo-Json -Depth 50 $Template)
            $Prepared = Invoke-Hook 'tpl-regulated'
            (Get-Verdict $Prepared).Count | Should -Be 0
            $Prepared.Current.remediation | Should -BeNullOrEmpty
        }

        It 'creates a missing policy in simulation with its rules and one restart, and sends exactly the writes the hook carried' {
            Set-Policies @(foreach ($Policy in $script:Cache['ExoAutoLabelPolicies']) { if ($Policy.Name -ne 'Regulated data policy') { $Policy } })
            Set-Rules @(foreach ($Row in $script:Cache['ExoAutoLabelRules']) { if ($Row.ParentPolicyName -ne 'Regulated data policy') { $Row } })
            $Prepared = Invoke-Hook 'tpl-regulated'
            $Prepared.Current.nonCompliantAutoLabelPolicies[0].State | Should -Be 'Missing'
            @($Prepared.Current.nonCompliantAutoLabelPolicies[0].Fields) | Should -Be @('Policy')
            $Writes = @($Prepared.Current.remediation.Writes)
            @($Writes | Where-Object { -not $_.Params.Contains('StartSimulation') }).Count | Should -Be 9
            $null = Invoke-Executor $Prepared
            @(Get-Sent) | Should -Be @(Get-Calls $Writes)
            $script:ExoCalls[0].cmdlet | Should -Be 'New-AutoSensitivityLabelPolicy'
            $script:ExoCalls[0].tenantid | Should -Be $script:Tenant
            $script:ExoCalls[0].cmdParams['Mode'] | Should -Be 'TestWithoutNotifications'
            $script:ExoCalls[0].cmdParams['ApplySensitivityLabel'] | Should -Be 'e0000000-0000-4000-8000-000000000001'
            Assert-RestartLast
        }

        It 'repairs a missing rule in one write plus the restart and reads compliant once the cache shows the rule' {
            Remove-CachedRule 'Regulated 4 SSN low-ODB'
            $Prepared = Invoke-Hook 'tpl-regulated'
            $Prepared.Current.nonCompliantAutoLabelPolicies[0].State | Should -Be 'Drift'
            @($Prepared.Current.nonCompliantAutoLabelPolicies[0].Fields) | Should -Be @('Rule/Regulated 4 SSN low-ODB')
            $Prepared.Current.nonCompliantAutoLabelPolicies[0].PSObject.Properties['Reason'] | Should -BeNullOrEmpty -Because 'a policy the standard can repair carries no reason to read'
            $null = Invoke-Executor $Prepared
            @(Get-SentCore) | Should -Be @('New-AutoSensitivityLabelRule AdvancedRule,Name,Policy,Workload')
            Assert-RestartLast
            $script:ExoCalls[0].cmdParams['Name'] | Should -Be 'Regulated 4 SSN low-ODB'
            $script:ExoCalls[0].cmdParams['Workload'] | Should -Be 'OneDriveForBusiness'

            $Fresh = ($script:Fixture | ConvertFrom-Json).Rules | Where-Object Name -EQ 'Regulated 4 SSN low-ODB'
            Set-Rules @(@($script:Cache['ExoAutoLabelRules']) + @($Fresh | Select-Object -Property $script:RuleSelect))
            $Again = Invoke-Hook 'tpl-regulated'
            (Get-Verdict $Again).Count | Should -Be 0
            $Again.Current.remediation | Should -BeNullOrEmpty
        }

        It 'grades a policy restricted by <Field> as ScopeDiffers and writes nothing, though it also has a rule to add' -ForEach @(
            @{ Field = 'PolicyConstraints'; Value = '{"AdministrativeUnit":["Finance"]}' }
            @{ Field = 'OneDriveSharedBy'; Value = @('a user') }
            @{ Field = 'OneDriveSharedByMemberOf'; Value = @('a group') }
            @{ Field = 'ExceptIfOneDriveSharedBy'; Value = @('a user') }
            @{ Field = 'ExceptIfOneDriveSharedByMemberOf'; Value = @('a group') }
        ) {
            Remove-CachedRule 'Regulated 4 SSN low-ODB'
            (Get-CachedPolicy 'Regulated data policy').$Field = $Value
            $Prepared = Invoke-Hook 'tpl-regulated'
            $Prepared.Current.nonCompliantAutoLabelPolicies[0].State | Should -Be 'ScopeDiffers'
            $Prepared.Current.remediation | Should -BeNullOrEmpty
            { Invoke-Executor $Prepared } | Should -Throw 'Deploying the auto-labeling policy template cannot fix this policy. *'
            $script:ExoCalls.Count | Should -Be 0
        }

        It 'grades a policy with empty scope fields as it did before' {
            $Policy = Get-CachedPolicy 'Regulated data policy'
            $Policy.PolicyConstraints = '{"AdministrativeUnit":[]}'
            foreach ($Field in 'OneDriveSharedBy', 'OneDriveSharedByMemberOf', 'ExceptIfOneDriveSharedBy', 'ExceptIfOneDriveSharedByMemberOf') { $Policy.$Field = @() }
            (Get-Verdict (Invoke-Hook 'tpl-regulated')).Count | Should -Be 0
        }

        It 'writes nothing and says why for <State>' -ForEach @(
            @{ State = 'LabelMissing'; Reason = '*the label ''Confidential - Finance'' does not exist in this tenant*Deploy the label first*'; Edit = { $script:Cache['ExoLabels'] = @(foreach ($Label in $script:Cache['ExoLabels']) { if ($Label.DisplayName -ne 'Confidential - Finance') { $Label } }) } }
            @{ State = 'RuleNameTaken'; Reason = '*the rule name ''Regulated 1 identifiers-SPO'' already belongs to auto-labeling policy ''Email only policy''*'; Edit = { $Row = $script:Cache['ExoAutoLabelRules'] | Where-Object Name -EQ 'Regulated 1 identifiers-SPO'; $Row.ParentPolicyName = 'Email only policy'; $Row.Policy = '00000000-0000-4000-8000-000000000002' } }
            @{ State = 'ScopeDiffers'; Reason = '*CIPP never widens a policy*'; Edit = { (Get-CachedPolicy 'Regulated data policy').SharePointLocation = @('https://contoso.sharepoint.com/sites/finance') } }
            @{ State = 'PendingDeletion'; Reason = '*is being deleted*'; Edit = { (Get-CachedPolicy 'Regulated data policy').Mode = 'PendingDeletion' } }
        ) {
            & $Edit
            $Prepared = Invoke-Hook 'tpl-regulated'
            $Prepared.Current.nonCompliantAutoLabelPolicies[0].State | Should -Be $State
            $Prepared.Current.nonCompliantAutoLabelPolicies[0].Reason | Should -BeLike $Reason
            $Prepared.Current.remediation | Should -BeNullOrEmpty
            (Get-Verdict $Prepared).Count | Should -BeGreaterThan 0
            { Invoke-Executor $Prepared } | Should -Throw 'Deploying the auto-labeling policy template cannot fix this policy. *'
            $script:ExoCalls.Count | Should -Be 0
        }
    }

    Context 'a policy that is on' {
        It 'is repaired like any other, in the same writes as a policy in simulation' {
            Remove-CachedRule 'Regulated 4 SSN low-ODB'
            (Get-CachedPolicy 'Regulated data policy').Mode = 'Enable'
            $Prepared = Invoke-Hook 'tpl-regulated'
            $Prepared.Current.nonCompliantAutoLabelPolicies[0].State | Should -Be 'Drift'
            $null = Invoke-Executor $Prepared
            @(Get-SentCore) | Should -Be @('New-AutoSensitivityLabelRule AdvancedRule,Name,Policy,Workload')
        }
    }

    Context 'policy mode' {
        It 'does not grade the mode of a policy that is on when the option is left out, "leave" or a label and value pair' -ForEach @(
            @{ Mode = $null }
            @{ Mode = 'leave' }
            @{ Mode = [pscustomobject]@{ label = 'Leave as it is'; value = 'leave' } }
        ) {
            (Get-CachedPolicy 'Regulated data policy').Mode = 'Enable'
            $Prepared = if ($null -eq $Mode) { Invoke-Hook 'tpl-regulated' } else { Invoke-Hook 'tpl-regulated' $Mode }
            (Get-Verdict $Prepared).Count | Should -Be 0
            $script:ExoCalls.Count | Should -Be 0
        }

        It 'sets a policy that is <Mode> back to simulation with exactly two writes under Keep in simulation' -ForEach @(
            @{ Mode = 'Enable' }
            @{ Mode = 'Disable' }
        ) {
            (Get-CachedPolicy 'Regulated data policy').Mode = $Mode
            $Prepared = Invoke-Hook 'tpl-regulated' 'simulation'
            $Prepared.Current.nonCompliantAutoLabelPolicies[0].State | Should -Be 'Drift'
            @($Prepared.Current.nonCompliantAutoLabelPolicies[0].Fields) | Should -Be @('Mode')
            $null = Invoke-Executor $Prepared
            @(Get-SentCore) | Should -Be @('Set-AutoSensitivityLabelPolicy Identity,Mode')
            Assert-RestartLast
            $script:ExoCalls[0].cmdParams['Mode'] | Should -Be 'TestWithoutNotifications'
            $script:ExoCalls[0].cmdParams['Identity'] | Should -Be 'Regulated data policy'
        }

        It 'sets a policy that is on back to simulation, then reports why nothing else could be written, when its label is missing' {
            (Get-CachedPolicy 'Regulated data policy').Mode = 'Enable'
            $script:Cache['ExoLabels'] = @(foreach ($Label in $script:Cache['ExoLabels']) { if ($Label.DisplayName -ne 'Confidential - Finance') { $Label } })
            $Prepared = Invoke-Hook 'tpl-regulated' 'simulation'
            $Prepared.Current.nonCompliantAutoLabelPolicies[0].State | Should -Be 'LabelMissing'
            $Prepared.Current.nonCompliantAutoLabelPolicies[0].Reason | Should -BeLike 'Only a return to simulation is possible because *Deploy the label first*'
            { Invoke-Executor $Prepared } | Should -Throw 'The auto-labeling policy was set back to simulation, and the template cannot fix anything else in it. *'
            @(Get-SentCore) | Should -Be @('Set-AutoSensitivityLabelPolicy Identity,Mode')
        }

        It 'leaves a policy that is in simulation alone under Keep in simulation' {
            $Prepared = Invoke-Hook 'tpl-regulated' ([pscustomobject]@{ label = 'Keep in simulation'; value = 'simulation' })
            (Get-Verdict $Prepared).Count | Should -Be 0
            $script:ExoCalls.Count | Should -Be 0
        }

        It 'grades a policy in simulation as not on under Expect it on, and writes nothing' {
            $Prepared = Invoke-Hook 'tpl-regulated' 'on'
            $Prepared.Current.nonCompliantAutoLabelPolicies[0].State | Should -Be 'NotOn'
            $Prepared.Current.nonCompliantAutoLabelPolicies[0].Reason | Should -BeLike '*turn it on from Auto-labeling Policies after reviewing the simulation.'
            $Prepared.Current.remediation | Should -BeNullOrEmpty
            (Get-Verdict $Prepared).Count | Should -BeGreaterThan 0
            { Invoke-Executor $Prepared } | Should -Throw '*turn it on from Auto-labeling Policies*'
            $script:ExoCalls.Count | Should -Be 0
        }

        It 'grades a policy that is on compliant under Expect it on' {
            (Get-CachedPolicy 'Regulated data policy').Mode = 'Enable'
            (Get-Verdict (Invoke-Hook 'tpl-regulated' 'on')).Count | Should -Be 0
        }

        It 'repairs drift on a policy in simulation under Expect it on without writing the mode, then names the step left' {
            Remove-CachedRule 'Regulated 4 SSN low-ODB'
            $Prepared = Invoke-Hook 'tpl-regulated' 'on'
            $Prepared.Current.nonCompliantAutoLabelPolicies[0].State | Should -Be 'Drift'
            @($Prepared.Current.nonCompliantAutoLabelPolicies[0].Fields) | Should -Be @('Rule/Regulated 4 SSN low-ODB', 'Mode')
            { Invoke-Executor $Prepared } | Should -Throw '*It is not on yet and this baseline expects it on: turn it on from Auto-labeling Policies after reviewing the simulation.'
            @(Get-SentCore) | Should -Be @('New-AutoSensitivityLabelRule AdvancedRule,Name,Policy,Workload')
            Assert-RestartLast
        }

        It 'creates a missing policy under Expect it on, then says it still has to be turned on' {
            Set-Policies @()
            Set-Rules @()
            $Prepared = Invoke-Hook 'tpl-regulated' 'on'
            @($Prepared.Current.nonCompliantAutoLabelPolicies[0].Fields) | Should -Be @('Policy', 'Mode')
            { Invoke-Executor $Prepared } | Should -Throw 'Created auto-labeling policy*then turn the policy on from Auto-labeling Policies.*'
            $script:ExoCalls[0].cmdlet | Should -Be 'New-AutoSensitivityLabelPolicy'
            Assert-RestartLast
        }

        It 'repairs a policy that is on under Expect it on without an error' {
            (Get-CachedPolicy 'Regulated data policy').Mode = 'Enable'
            Remove-CachedRule 'Regulated 4 SSN low-ODB'
            { Invoke-Executor (Invoke-Hook 'tpl-regulated' 'on') } | Should -Not -Throw
            @(Get-Sent) | Should -Be @('New-AutoSensitivityLabelRule AdvancedRule,Name,Policy,Workload')
        }

        It 'reports a policy mode it does not know as a configuration error' {
            $Prepared = Invoke-Hook 'tpl-regulated' 'enable'
            $Prepared.Current | Should -BeNullOrEmpty
            $Prepared.ConfigError | Should -BeTrue
            $Prepared.NoDataReason | Should -BeLike "the policy mode 'enable' is not one of*"
        }
    }

    Context 'the label name variable' {
        BeforeEach {
            $Variable = Copy-Object ($script:Fixture | ConvertFrom-Json).Templates.Regulated
            $Variable.ApplySensitivityLabel.DisplayName = '%FinanceLabel%'
            Set-Template 'tpl-variable' (ConvertTo-Json -Depth 50 $Variable)
        }
        It 'fills the label name with the tenant''s own value and grades against it' {
            $script:Variables = @{ FinanceLabel = 'Old label' }
            (Invoke-Hook 'tpl-variable').Current.nonCompliantAutoLabelPolicies[0].State | Should -Be 'LabelMissing'
            $script:Variables = @{ FinanceLabel = 'Confidential - Finance' }
            (Get-Verdict (Invoke-Hook 'tpl-variable')).Count | Should -Be 0
        }

        It 'names the variable and writes nothing when it has no value for the tenant' {
            $script:Variables = @{ FinanceLabel = '' }
            $Prepared = Invoke-Hook 'tpl-variable'
            $Prepared.Current.nonCompliantAutoLabelPolicies[0].State | Should -Be 'LabelMissing'
            $Prepared.Current.nonCompliantAutoLabelPolicies[0].Reason | Should -BeLike 'Nothing was written: the label ''%FinanceLabel%'' does not exist*holds a variable that has no value for this tenant*'
            $Prepared.Current.remediation | Should -BeNullOrEmpty
            (Get-Verdict $Prepared).Count | Should -BeGreaterThan 0
            { Invoke-Executor $Prepared } | Should -Throw '*holds a variable that has no value*'
            $script:ExoCalls.Count | Should -Be 0
        }

        It 'names the variable and writes nothing when the parent label variable has no value' {
            $Template = Copy-Object ($script:Fixture | ConvertFrom-Json).Templates.Regulated
            $Template.ApplySensitivityLabel = [pscustomobject]@{ DisplayName = 'Highly Restricted'; ParentDisplayName = '%ParentLabel%' }
            Set-Template 'tpl-parent' (ConvertTo-Json -Depth 50 $Template)
            $script:Variables = @{ ParentLabel = '' }
            $Prepared = Invoke-Hook 'tpl-parent'
            $Prepared.Current.nonCompliantAutoLabelPolicies[0].State | Should -Be 'LabelMissing'
            $Prepared.Current.nonCompliantAutoLabelPolicies[0].Reason | Should -BeLike '*%ParentLabel%*holds a variable that has no value for this tenant*'
            $script:ExoCalls.Count | Should -Be 0
        }

        It 'still sets a policy that is on back to simulation under Keep in simulation when the variable is <Case>' -ForEach @(
            @{ Case = 'empty'; Variables = @{ FinanceLabel = '' } }
            @{ Case = 'not defined'; Variables = @{} }
        ) {
            $script:Variables = $Variables
            (Get-CachedPolicy 'Regulated data policy').Mode = 'Enable'
            { Invoke-Executor (Invoke-Hook 'tpl-variable' 'simulation') } | Should -Throw 'The auto-labeling policy was set back to simulation*holds a variable that has no value*'
            @(Get-SentCore) | Should -Be @('Set-AutoSensitivityLabelPolicy Identity,Mode')
        }

        It 'leaves a variable the tenant does not define to the compare, which names it' {
            $script:Variables = @{}
            $Prepared = Invoke-Hook 'tpl-variable'
            $Prepared.Current.nonCompliantAutoLabelPolicies[0].State | Should -Be 'LabelMissing'
            $Prepared.Current.nonCompliantAutoLabelPolicies[0].Reason | Should -BeLike '*holds a variable that has no value for this tenant*'
            $script:ExoCalls.Count | Should -Be 0
        }
    }

    Context 'what the cache can and cannot establish' {
        It 'creates a policy only when the policy cache records an explicit zero' {
            Set-Policies @()
            Set-Rules @()
            $Prepared = Invoke-Hook 'tpl-regulated'
            $Prepared.Current.nonCompliantAutoLabelPolicies[0].State | Should -Be 'Missing'
            $null = Invoke-Executor $Prepared
            $script:ExoCalls[0].cmdlet | Should -Be 'New-AutoSensitivityLabelPolicy'
        }

        It 'writes nothing when the policy cache is empty and <Case>' -ForEach @(
            @{ Case = 'was never collected'; Count = $null; Reason = $null }
            @{ Case = 'counts rows it cannot return'; Count = [pscustomobject]@{ RowKey = 'ExoAutoLabelPolicies-Count'; DataCount = [int64]3 }; Reason = '*cannot tell whether auto-labeling policy ''Regulated data policy'' exists*' }
            @{ Case = 'has a count row without a count'; Count = [pscustomobject]@{ RowKey = 'ExoAutoLabelPolicies-Count' }; Reason = '*cannot be read*' }
        ) {
            $script:Cache['ExoAutoLabelPolicies'] = @()
            $script:Counts['ExoAutoLabelPolicies'] = $Count
            $Prepared = Invoke-Hook 'tpl-regulated'
            $Prepared.Current | Should -BeNullOrEmpty
            if ($Reason) { $Prepared.NoDataReason | Should -BeLike $Reason } else { $Prepared.NoDataReason | Should -BeNullOrEmpty }
            { Invoke-Executor $Prepared } | Should -Throw 'Nothing was written*'
            $script:ExoCalls.Count | Should -Be 0
        }

        It 'writes nothing when the rule cache is empty and <Case>' -ForEach @(
            @{ Case = 'was never collected'; Count = $null; Reason = $null }
            @{ Case = 'counts rows it cannot return'; Count = [pscustomobject]@{ RowKey = 'ExoAutoLabelRules-Count'; DataCount = [int64]4 }; Reason = '*cannot tell which rules auto-labeling policy ''Regulated data policy'' has*' }
        ) {
            $script:Cache['ExoAutoLabelRules'] = @()
            $script:Counts['ExoAutoLabelRules'] = $Count
            $Prepared = Invoke-Hook 'tpl-regulated'
            $Prepared.Current | Should -BeNullOrEmpty
            if ($Reason) { $Prepared.NoDataReason | Should -BeLike $Reason } else { $Prepared.NoDataReason | Should -BeNullOrEmpty }
            $script:ExoCalls.Count | Should -Be 0
        }

        It 'collects a rule cache that was never collected through the policy collector, once' {
            $script:Cache['ExoAutoLabelRules'] = @()
            $script:Counts['ExoAutoLabelRules'] = $null
            $null = Invoke-Hook 'tpl-regulated'
            @($script:Collected) | Should -Be @('ExoAutoLabelPolicies')
        }

        It 'reads the policies after collecting the rules, because the one collector rewrites both' {
            $script:Fresh = @{ Policies = $script:Cache['ExoAutoLabelPolicies']; Rules = $script:Cache['ExoAutoLabelRules'] }
            Set-Policies @()
            $script:Cache['ExoAutoLabelRules'] = @()
            $script:Counts['ExoAutoLabelRules'] = $null
            $script:OnCollect = { Set-Policies $script:Fresh.Policies; Set-Rules $script:Fresh.Rules }
            $Prepared = Invoke-Hook 'tpl-regulated'
            @($script:Collected) | Should -Be @('ExoAutoLabelPolicies')
            (Get-Verdict $Prepared).Count | Should -Be 0
        }

        It 'collects a label cache that was never collected through the label collector, once' {
            $script:Cache['ExoLabels'] = @()
            $script:Counts['ExoLabels'] = $null
            $null = Invoke-Hook 'tpl-regulated'
            @($script:Collected) | Should -Be @('ExoLabels')
        }

        It 'does not collect anything when every cache holds rows' {
            $null = Invoke-Hook 'tpl-regulated'
            $script:Collected.Count | Should -Be 0
        }

        It 'writes nothing from <Type> rows collected before the cache held Guid' -ForEach @(@{ Type = 'ExoLabels' }, @{ Type = 'ExoAutoLabelPolicies' }) {
            $script:Cache[$Type] = @(foreach ($Row in $script:Cache[$Type]) { $Row | Select-Object -Property * -ExcludeProperty Guid })
            $Prepared = Invoke-Hook 'tpl-regulated'
            $Prepared.Current | Should -BeNullOrEmpty
            $Prepared.NoDataReason | Should -BeLike '*collected before CIPP stored the fields*'
        }

        It 'leaves a label cache that was never collected to the engine' {
            $script:Cache['ExoLabels'] = @()
            $script:Counts['ExoLabels'] = $null
            (Invoke-Hook 'tpl-regulated').Current | Should -BeNullOrEmpty
        }

        It 'ignores a warning Microsoft returned in place of rules: <Case>' -ForEach @(
            @{ Case = 'beside the rules'; Keep = $true }
            @{ Case = 'instead of every rule of the policy'; Keep = $false }
        ) {
            $Warnings = @('The rule ''Regulated 3 classifier-SPO'' could not be read.', [pscustomobject]@{ Message = 'Missing Model' }, [pscustomobject]@{ Name = $null; Guid = $null })
            Set-Rules (@(if ($Keep) { $script:Cache['ExoAutoLabelRules'] }) + $Warnings)
            $Prepared = Invoke-Hook 'tpl-regulated'
            if ($Keep) {
                (Get-Verdict $Prepared).Count | Should -Be 0
            } else {
                $Prepared.Current.nonCompliantAutoLabelPolicies[0].State | Should -Be 'Drift'
                @($Prepared.Current.remediation.Writes.Cmdlet | Where-Object { $_ -eq 'New-AutoSensitivityLabelRule' }).Count | Should -Be 8
            }
        }
    }

    Context 'configuration' {
        It 'reports a <Case> as a configuration error' -ForEach @(
            @{ Case = 'deleted template'; Reference = 'tpl-gone'; Reason = '*no longer exists*' }
            @{ Case = 'blank picker'; Reference = ''; Reason = $null }
            @{ Case = 'template the compare refuses'; Reference = 'tpl-bad'; Reason = '*the template holds ''Mode''*' }
        ) {
            Set-Template 'tpl-bad' '{"Name":"Regulated data policy","Mode":"Enable","ApplySensitivityLabel":{"DisplayName":"Confidential - Finance"},"SharePointLocation":["All"],"Rules":[]}'
            $Prepared = Invoke-Hook $Reference
            $Prepared.Current | Should -BeNullOrEmpty
            $Prepared.ConfigError | Should -BeTrue
            if ($Reason) { $Prepared.NoDataReason | Should -BeLike $Reason }
        }

        It 'reads a template with <Case> as a configuration error, never as compliant' -ForEach @(
            @{ Case = 'no Rules'; Json = '{"Name":"Regulated data policy","ApplySensitivityLabel":{"DisplayName":"Confidential - Finance"},"SharePointLocation":["All"]}' }
            @{ Case = 'null Rules'; Json = '{"Name":"Regulated data policy","ApplySensitivityLabel":{"DisplayName":"Confidential - Finance"},"SharePointLocation":["All"],"Rules":null}' }
        ) {
            Set-Template 'tpl-norules' $Json
            $Prepared = Invoke-Hook 'tpl-norules'
            $Prepared.Current | Should -BeNullOrEmpty
            $Prepared.ConfigError | Should -BeTrue
            $Prepared.NoDataReason | Should -BeLike '*the template needs Rules, a list with one entry per rule*'
            $script:ExoCalls.Count | Should -Be 0
        }

        It 'resolves the picker stored as a label and value pair' {
            (Get-Verdict (Invoke-Hook ([pscustomobject]@{ label = 'Regulated data policy'; value = 'tpl-regulated' }))).Count | Should -Be 0
        }

        It 'reports two templates for one policy in this tenant''s baselines and writes nothing' {
            Set-Template 'tpl-twin' (Get-Content -Raw -Path /dev/null | ForEach-Object { $_ })
            Set-Template 'tpl-twin' (ConvertTo-Json -Depth 50 (Copy-Object ($script:Fixture | ConvertFrom-Json).Templates.Regulated))
            $script:WorkItems = @(
                [pscustomobject]@{ BaseName = 'AutoSensitivityLabelPolicyTemplate'; Variables = [pscustomobject]@{ autoSensitivityLabelPolicyTemplate = 'tpl-regulated' } }
                [pscustomobject]@{ BaseName = 'AutoSensitivityLabelPolicyTemplate'; Variables = [pscustomobject]@{ autoSensitivityLabelPolicyTemplate = [pscustomobject]@{ label = 'Twin'; value = 'tpl-twin' } } }
            )
            foreach ($Reference in 'tpl-regulated', 'tpl-twin') {
                $Prepared = Invoke-Hook $Reference
                $Prepared.Current | Should -BeNullOrEmpty
                $Prepared.ConfigError | Should -BeTrue
                $Prepared.NoDataReason | Should -BeLike "another auto-labeling policy template in this tenant's baselines also describes auto-labeling policy 'Regulated data policy'*"
            }
        }

        It 'grades a template whose namesake is stored but not applied to this tenant, and looks up the baselines only then' {
            (Get-Verdict (Invoke-Hook 'tpl-regulated')).Count | Should -Be 0
            Should -Invoke Get-CIPPBaselineWorkItems -Times 0 -Exactly
            Set-Template 'tpl-twin' (ConvertTo-Json -Depth 50 (Copy-Object ($script:Fixture | ConvertFrom-Json).Templates.Regulated))
            $script:WorkItems = @([pscustomobject]@{ BaseName = 'AutoSensitivityLabelPolicyTemplate'; Variables = [pscustomobject]@{ autoSensitivityLabelPolicyTemplate = 'tpl-regulated' } })
            (Get-Verdict (Invoke-Hook 'tpl-regulated')).Count | Should -Be 0
            Should -Invoke Get-CIPPBaselineWorkItems -Times 1 -Exactly
        }
    }

    Context 'the executor' {
        It 'does nothing without a read' {
            { Invoke-CIPPBaselineAutoSensitivityLabelPolicyTemplate -Remediate $null -TenantFilter $script:Tenant -Current $null } | Should -Throw 'Nothing was written*'
        }

        It 'stops at the first write Microsoft refuses and throws the plain reason' {
            Set-Policies @(foreach ($Policy in $script:Cache['ExoAutoLabelPolicies']) { if ($Policy.Name -ne 'Regulated data policy') { $Policy } })
            Set-Rules @(foreach ($Row in $script:Cache['ExoAutoLabelRules']) { if ($Row.ParentPolicyName -ne 'Regulated data policy') { $Row } })
            $Prepared = Invoke-Hook 'tpl-regulated'
            $script:FailOn = 3
            { Invoke-Executor $Prepared } | Should -Throw '*failed in contoso.onmicrosoft.com: Microsoft refused the write*'
            $script:ExoCalls.Count | Should -Be 3
        }
    }

    It 'reads only the cache: no Exchange or Graph call in the hook or the executor' {
        foreach ($File in $script:HookFile, $script:ExecutorFile) {
            $Ast = [System.Management.Automation.Language.Parser]::ParseFile($File, [ref]$null, [ref]$null)
            $Names = @($Ast.FindAll({ param($Node) $Node -is [System.Management.Automation.Language.CommandAst] }, $true) | ForEach-Object { $_.GetCommandName() })
            @($Names -match '^New-(Exo|Graph)|^Get-(Exo|Graph)|^Invoke-(Graph|Exo)') | Should -BeNullOrEmpty
        }
    }
}

Describe 'AutoSensitivityLabelPolicyTemplate cache fields and definition' {
    BeforeAll {
        $Hook = [System.Management.Automation.Language.Parser]::ParseFile($script:HookFile, [ref]$null, [ref]$null)
        $script:HookFields = @{}
        foreach ($Command in $Hook.FindAll({ param($Node) $Node -is [System.Management.Automation.Language.CommandAst] -and $Node.GetCommandName() -in 'New-CIPPDbRequest', 'Get-CIPPBaselineCacheRows' }, $true)) {
            $Elements = @($Command.CommandElements)
            $Type = $null
            for ($i = 1; $i -lt $Elements.Count - 1; $i++) {
                if ($Elements[$i].ParameterName -eq 'Type') { $Type = $Elements[$i + 1].Value }
                if ($Elements[$i].ParameterName -eq 'Fields') { $script:HookFields[$Type] = @($Elements[$i + 1].FindAll({ param($Node) $Node -is [System.Management.Automation.Language.StringConstantExpressionAst] }, $true).Value) }
            }
        }
        # What Compare-CIPPAutoSensitivityLabelPolicy reads of a cached row
        $script:CompareFields = @{
            ExoAutoLabelPolicies = @('Name', 'Guid', 'Mode', 'ApplySensitivityLabel', 'OverwriteLabel', 'ApplySensitivityLabelOverwriteWorkloads', 'PolicyRBACScopes', 'PolicyConstraints', 'OneDriveSharedBy', 'OneDriveSharedByMemberOf', 'ExceptIfOneDriveSharedBy', 'ExceptIfOneDriveSharedByMemberOf') + @(foreach ($Workload in 'Exchange', 'SharePoint', 'OneDrive') { foreach ($Suffix in 'Location', 'LocationException', 'AdaptiveScopes', 'AdaptiveScopesException', 'Sender', 'SenderException', 'SenderMemberOf', 'SenderMemberOfException') { if ($Workload -eq 'Exchange' -or $Suffix -notlike 'Sender*') { "$Workload$Suffix" } } })
            ExoAutoLabelRules    = @('Name', 'Guid', 'Policy', 'ParentPolicyName', 'LogicalWorkload', 'Disabled', 'AdvancedRule')
            ExoLabels            = @('Name', 'DisplayName', 'Guid', 'ParentId', 'Mode')
        }
    }

    It 'asks the cache for every field the compare reads of <Type>, and only fields the collector caches' -ForEach @(
        @{ Type = 'ExoAutoLabelPolicies'; Select = 'PolicySelect' }
        @{ Type = 'ExoAutoLabelRules'; Select = 'RuleSelect' }
        @{ Type = 'ExoLabels'; Select = 'LabelSelect' }
    ) {
        $script:HookFields[$Type].Count | Should -BeGreaterThan 4
        foreach ($Field in $script:CompareFields[$Type]) { $script:HookFields[$Type] | Should -Contain $Field -Because "the compare reads $Field of $Type" }
        foreach ($Field in $script:HookFields[$Type]) { (Get-Variable -Scope Script -Name $Select).Value | Should -Contain $Field -Because "the collector must cache $Field for $Type" }
        if ($Type -ne 'ExoLabels') { foreach ($Field in (Get-Variable -Scope Script -Name $Select).Value) { $script:HookFields[$Type] | Should -Contain $Field -Because "nothing reads $Field of $Type, so the collector must not cache it" } }
    }

    It 'matches what the compare reads: every Exchange, SharePoint and OneDrive scope field of the policy is graded' {
        $Compare = Get-Content (Join-Path $script:RepoRoot 'Modules/CIPPCore/Public/Compare-CIPPAutoSensitivityLabelPolicy.ps1') -Raw
        $Compare | Should -Match '\^\(Exchange\|SharePoint\|OneDrive\)\(Location\|LocationException\|AdaptiveScopes\|AdaptiveScopesException\|Sender\|SenderException\|SenderMemberOf\|SenderMemberOfException\)\$'
    }

    It 'is licensed for Information Protection for Office 365 - Premium only, as the collector is' {
        @($script:Definition.requiredCapabilities) | Should -Be @('MIP_S_CLP2')
        (Get-Content (Join-Path $script:RepoRoot 'Modules/CIPPDB/Public/DBCache/Set-CIPPDBCacheExoAutoLabelPolicies.ps1') -Raw) | Should -Match '\$Capabilities\.MIP_S_CLP2 -ne \$true'
    }

    It 'collects the policy cache on a miss and declares all three caches' {
        $script:Definition.read.cacheType | Should -Be 'ExoAutoLabelPolicies'
        $script:Definition.read.freshnessType | Should -Be 'ExoAutoLabelPolicies'
        @($script:Definition.read.requiredCaches) | Should -Be @('ExoLabels', 'ExoAutoLabelPolicies', 'ExoAutoLabelRules')
    }

    It 'names one template per instance from the auto-labeling template partition' {
        $script:Definition.instanceIdentity | Should -Be 'autoSensitivityLabelPolicyTemplate'
        $script:Definition.multiple | Should -BeTrue
        $script:Definition.identity.partition | Should -Be 'AutoSensitivityLabelPolicyTemplate'
        $Picker = $script:Definition.variables.autoSensitivityLabelPolicyTemplate
        $Picker.required | Should -BeTrue
        $Picker.api.url | Should -Be '/api/ListAutoSensitivityLabelPolicyTemplates'
        $Picker.api.valueField | Should -Be 'GUID'
    }

    It 'offers the three policy modes and leaves the mode alone by default' {
        $Mode = $script:Definition.variables.policyMode
        @($Mode.options.value) | Should -Be @('leave', 'simulation', 'on')
        @($Mode.options.label) | Should -Be @('Leave as it is', 'Keep in simulation', 'Expect it on')
        $Mode.default | Should -Be 'leave'
    }

    It 'tells a technician the truth about what remediation replaces, and names the prerequisite standard and its PDF option as they are labelled' {
        $Prerequisite = Get-Content (Join-Path $script:RepoRoot 'Config/BaselineStandards/SharePoint Standards/SPSensitivityLabels.json') -Raw | ConvertFrom-Json
        $Help = $script:Definition.helpText
        $Help | Should -BeLike '*never removes a rule or a location*'
        $Help | Should -BeLike '*replaces the whole condition of a rule the template names when it differs, including a condition added by hand in Purview*'
        $Help | Should -Not -BeLike '*or a condition*'
        $Help | Should -BeLike "*(see the standard $($Prerequisite.label))*"
        $Prerequisite.variables.EnableSensitivityLabelForPDF.label | Should -Be 'Sensitivity labels for PDF files'
        $Help | Should -BeLike '*skips every PDF file until that standard''s option "Sensitivity labels for PDF files" is On, and it cannot label a PDF that is signed or password-protected*'
        $script:Definition.docsDescription | Should -BeLike '*"Sensitivity labels for PDF files" is On*'
    }

    It 'resolves the hook and the executor the engine will call' {
        $script:Definition.prepare | Should -Be 'Get-CIPPBaselineAutoSensitivityLabelPolicyTemplateState'
        $script:Definition.remediate.executor | Should -Be 'AutoSensitivityLabelPolicyTemplate'
        Get-Command Invoke-CIPPBaselineAutoSensitivityLabelPolicyTemplate | Should -Not -BeNullOrEmpty
    }
}

Describe 'AutoSensitivityLabelPolicyTemplate in the baseline engine' {
    BeforeEach {
        $Reads = $script:Fixture | ConvertFrom-Json
        $script:Cache = @{
            ExoLabels            = @(foreach ($Row in $Reads.Labels) { $Row | Select-Object -Property $script:LabelSelect | ConvertTo-Json -Depth 10 | ConvertFrom-Json })
            ExoAutoLabelPolicies = @(foreach ($Row in $Reads.Policies) { $Row | Select-Object -Property $script:PolicySelect | ConvertTo-Json -Depth 10 | ConvertFrom-Json })
            ExoAutoLabelRules    = @(foreach ($Row in $Reads.Rules) { $Row | Select-Object -Property $script:RuleSelect | ConvertTo-Json -Depth 20 | ConvertFrom-Json })
        }
        $script:Counts = @{
            ExoLabels            = [pscustomobject]@{ RowKey = 'ExoLabels-Count'; DataCount = [int64]5 }
            ExoAutoLabelPolicies = [pscustomobject]@{ RowKey = 'ExoAutoLabelPolicies-Count'; DataCount = [int64]2 }
            ExoAutoLabelRules    = [pscustomobject]@{ RowKey = 'ExoAutoLabelRules-Count'; DataCount = [int64]9 }
        }
        $script:TemplateRows = @()
        Set-Template 'tpl-regulated' (ConvertTo-Json -Depth 50 $Reads.Templates.Regulated)
        $script:Variables = @{}
        $script:WorkItems = @()
        $script:Capabilities = [pscustomobject]@{ MIP_S_CLP2 = $true }
        $script:FailOn = 0
        $script:ExoCalls.Clear()
        $script:Collected.Clear()
        Mock New-CIPPDbRequest { foreach ($Row in @($script:Cache[$Type])) { $Row } }
        Remove-CachedRule 'Regulated 4 SSN low-ODB'
    }

    It '<Case>' -ForEach @(
        @{ Case = 'reports drift and writes nothing when remediation is off'; Remediate = $false; Force = $false; Mode = $null; Outcome = 'Drift'; Writes = 0 }
        @{ Case = 'sends the repair when remediation is on'; Remediate = $true; Force = $false; Mode = $null; Outcome = 'Remediated'; Writes = 1 }
        @{ Case = 'sends the repair and reads Error, not Remediated, under Expect it on while the policy is in simulation'; Remediate = $true; Force = $false; Mode = 'on'; Outcome = 'Error'; Writes = 1 }
        @{ Case = 'reads Error and writes nothing under Expect it on when a policy in simulation has nothing to repair'; Remediate = $true; Force = $false; Mode = 'on'; Outcome = 'Error'; Writes = 0; Fix = $true }
    ) {
        if ($Fix) { Set-Rules @(@($script:Cache['ExoAutoLabelRules']) + @(($script:Fixture | ConvertFrom-Json).Rules | Where-Object Name -EQ 'Regulated 4 SSN low-ODB' | Select-Object -Property $script:RuleSelect)) }
        $Variables = [pscustomobject]@{ autoSensitivityLabelPolicyTemplate = 'tpl-regulated' }
        if ($Mode) { $Variables | Add-Member -NotePropertyName policyMode -NotePropertyValue $Mode }
        $Item = @{ TenantFilter = $script:Tenant; Standard = 'AutoSensitivityLabelPolicyTemplate#1'; BaseName = 'AutoSensitivityLabelPolicyTemplate'; Variables = $Variables; Tiers = @(); AlertEnabled = $false; RemediateEnabled = $Remediate }
        $Result = Invoke-CIPPBaselineStandard -Item $Item -Mode 'run' -Force:$Force
        $Result.Outcome | Should -Be $Outcome
        @($script:ExoCalls | Where-Object { -not $_.cmdParams.Contains('StartSimulation') }).Count | Should -Be $Writes
        $script:Collected.Count | Should -Be 0
        if ($Outcome -eq 'Remediated') { $Result.CacheType | Should -Be @('ExoAutoLabelPolicies', 'ExoAutoLabelRules', 'ExoLabels') }
    }

    It 'skips a tenant without Information Protection for Office 365 - Premium without reading the cache' {
        $script:Capabilities = [pscustomobject]@{ EXCHANGE_S_STANDARD = $true; RMS_S_PREMIUM = $true; MIP_S_CLP1 = $true }
        $Item = @{ TenantFilter = $script:Tenant; Standard = 'AutoSensitivityLabelPolicyTemplate#1'; BaseName = 'AutoSensitivityLabelPolicyTemplate'; Variables = [pscustomobject]@{ autoSensitivityLabelPolicyTemplate = 'tpl-regulated' }; Tiers = @(); AlertEnabled = $false; RemediateEnabled = $true }
        (Invoke-CIPPBaselineStandard -Item $Item -Mode 'run').Outcome | Should -Be 'Skipped-License'
        Should -Invoke New-CIPPDbRequest -Times 0 -Exactly
        $script:ExoCalls.Count | Should -Be 0
    }
}
