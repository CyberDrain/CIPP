# DefenderDetectionRuleTemplate: keeps one custom detection rule per template on a tenant, comparing CIPP's cache and writing
# the difference. Every live side is Microsoft Graph v1.0's own saved answer (Fixtures/DefenderDetectionRules), read through
# the real reader and stored as the cache stores it. Microsoft is never read by the hook or the executor.

BeforeAll {
    $script:RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    Add-Type -Path (Join-Path $script:RepoRoot 'Shared/CIPPSharp/bin/CIPPSharp.dll') -ErrorAction SilentlyContinue
    $Baselines = Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public'
    $script:Definition = Get-Content (Join-Path $script:RepoRoot 'Config/BaselineStandards/Templates/DefenderDetectionRuleTemplate.json') -Raw | ConvertFrom-Json

    $script:Reads = 0
    $script:Answers = @()
    $script:Writes = [System.Collections.Generic.List[object]]::new()
    function New-GraphGetRequest { param($uri, $tenantid, $AsApp) $script:Reads++; $script:Answers }
    function New-GraphPOSTRequest {
        param($uri, $tenantid, $body, $type = 'POST', $AsApp)
        $script:Writes.Add([pscustomobject]@{ uri = $uri; tenantid = $tenantid; type = $type; asApp = $AsApp; raw = $body; body = ($body | ConvertFrom-Json) })
        if ($script:Refusal) { throw $script:Refusal }
        if ($script:RefuseType -eq $type) { throw $script:RefuseWith }
    }
    function Get-CIPPDbItem {
        param($TenantFilter, $Type, [switch]$CountsOnly)
        if ($CountsOnly) { $script:CacheRows.Where({ $_.RowKey -like '*-Count' }) } else { $script:CacheRows }
    }
    function Get-CippTable { param($tablename) @{ TableName = $tablename } }
    function Get-CIPPAzDataTableEntity { [CmdletBinding()] param($TableName, $Filter, $Property) if ($TableName -eq 'BaselineAlignment') { $script:LastResult } elseif ($TableName -eq 'templates') { foreach ($Row in $script:TemplateRows) { if ($Filter -like "*PartitionKey eq '$($Row.PartitionKey)'*") { $Row } } } }
    function Get-CIPPBaselineWorkItems { param($TenantFilter) $script:WorkItems }
    function Set-CIPPDBCacheDefenderDetectionRules { param($TenantFilter) $script:Collected++ }
    function Write-LogMessage { param($headers, $API, $tenant, $message, $Sev, $LogData) }
    function Get-CippException { param($Exception) [pscustomobject]@{ NormalizedError = "$($Exception.Exception.Message)" } }
    function Set-CippBaselineRunContext { param($RunId) }
    function Get-CIPPBaselineDefinition { param($Name) $script:Definition }
    function ConvertTo-CIPPODataFilterValue { param($Value, $Type) "$Value" }
    function Add-CIPPAzDataTableEntity { param($Entity, [switch]$Force) }
    function Remove-CIPPAzDataTableEntity { param($Entity, [switch]$Force) }
    function Add-CIPPBaselineHistoryEvent { param($TenantFilter, $Standard, $Mode, $TriggeredBy, $Outcome, $Detail, $RunId, $Remediated) }
    function Set-CIPPBaselineResult { param($Result, $Prior, $RunId, $Detail) $script:Detail = $Detail }
    function Send-CIPPBaselineAlert { param($Result) }
    function Get-CIPPTextReplacement { param($TenantFilter, $Text, [switch]$EscapeForJson) $Text }
    function Get-CIPPTenantCapabilities { param($TenantFilter) $script:Capabilities }
    function Wait-CIPPBaselineCacheReady { param($TenantFilter, $Definition, $RunId) $false }

    foreach ($File in 'Get-CIPPIntuneCompareExclusions', 'Compare-CIPPIntuneObject', 'ConvertTo-CIPPDefenderAlertContent', 'Resolve-CIPPDefenderDetectionRuleTemplate', 'Get-CIPPDefenderDetectionRule') {
        . (Join-Path $script:RepoRoot "Modules/CIPPCore/Public/$File.ps1")
    }
    foreach ($File in 'Get-CIPPBaselineCommand', 'Get-CIPPBaselineCacheRows', 'Test-CIPPBaselineCacheCollected', 'Expand-CIPPBaselineToken', 'Invoke-CIPPBaselineStandard') {
        . (Join-Path $Baselines "Helpers/$File.ps1")
    }
    . (Join-Path $Baselines 'PrepareHooks/Get-CIPPBaselineDefenderDetectionRuleTemplateState.ps1')
    . (Join-Path $Baselines 'Executors/Invoke-CIPPBaselineDefenderDetectionRuleTemplate.ps1')

    $script:Tenant = 'contoso.onmicrosoft.com'
    $script:Id = '4e378273-4c34-4ff9-9d07-5bf1cb13fbb0'
    $script:RuleId = "cipp-$($script:Id)"

    function Get-Fixture($Name) { Get-Content (Join-Path $script:RepoRoot "Tests/Fixtures/DefenderDetectionRules/$Name.json") -Raw | ConvertFrom-Json -Depth 30 }
    function Copy-Object($Value) { $Value | ConvertTo-Json -Depth 30 | ConvertFrom-Json -Depth 30 }

    # A template as the form saves it, from the body the probe sent Microsoft.
    function New-Template($Sent) {
        $Alert = $Sent.detectionAction.alertTemplate
        $Template = [ordered]@{
            displayName      = $Sent.displayName
            alertTitle       = $Alert.title
            alertDescription = $Alert.description
            severity         = $Alert.severity
            frequency        = $Sent.schedule.frequency -ceq 'PT24H' ? 'P1D' : $Sent.schedule.frequency
            queryText        = $Sent.queryCondition.queryText
            tactics          = $Alert.tactics
            entityMappings   = $Alert.entityMappings
        }
        if ($Alert.recommendedActions) { $Template.recommendedActions = $Alert.recommendedActions }
        if ($Alert.customDetails) { $Template.customDetails = $Alert.customDetails }
        [pscustomobject]$Template
    }
    function Set-Template($Template, $RowKey = $script:Id) {
        $script:TemplateRows = @(@($script:TemplateRows).Where({ $_ -and $_.RowKey -ne $RowKey })) + @([pscustomobject]@{ PartitionKey = 'DefenderDetectionRuleTemplate'; RowKey = $RowKey; JSON = (ConvertTo-Json -InputObject $Template -Depth 30) })
    }
    # A saved answer as Microsoft gives it, under this template's id and switched on.
    function New-Answer($Answer, $Status = 'enabled') {
        $Rule = Copy-Object $Answer
        $Rule.id = $script:RuleId
        $Rule.status = $Status
        $Rule
    }
    # Reads answers through the real reader and stores the rows as Add-CIPPDbItem does.
    function Set-Cache([object[]]$Answers) {
        $script:Answers = $Answers
        $Rules = @(Get-CIPPDefenderDetectionRule -TenantFilter $script:Tenant)
        $script:CacheRows = @(
            [pscustomobject]@{ RowKey = 'DefenderDetectionRules-Count'; DataCount = $Rules.Count }
            foreach ($Rule in $Rules) { [pscustomobject]@{ RowKey = "DefenderDetectionRules-$($Rule.id)"; Data = [CIPP.CippJson]::ToJson($Rule, 100) } }
        )
        $script:Reads = 0
    }
    function Invoke-Hook($Reference = $script:Id) {
        Get-CIPPBaselineDefenderDetectionRuleTemplateState -Item ([pscustomobject]@{ Variables = [pscustomobject]@{ defenderDetectionRuleTemplate = $Reference } }) -TenantFilter $script:Tenant
    }
    function Invoke-Executor($Prepared) { Invoke-CIPPBaselineDefenderDetectionRuleTemplate -Remediate $null -TenantFilter $script:Tenant -Current $Prepared.Current }
    function Get-Entry($Prepared) { @($Prepared.Current.nonCompliantDetectionRules)[0] }
    function Get-Fields($Prepared) { @((Get-Entry $Prepared).Fields) }
    function Get-Canonical($Value) {
        if ($Value -is [System.Management.Automation.PSCustomObject]) {
            $Sorted = [ordered]@{}
            foreach ($Name in ($Value.PSObject.Properties.Name | Sort-Object)) { $Sorted[$Name] = Get-Canonical $Value.$Name }
            return [pscustomobject]$Sorted
        }
        if ($Value -is [array]) { return , @(foreach ($Item in $Value) { Get-Canonical $Item }) }
        $Value
    }
    function ConvertTo-Canonical($Value) { Get-Canonical $Value | ConvertTo-Json -Depth 30 -Compress }
    # The standard's own result row as Set-CIPPBaselineResult leaves it after a write.
    function New-LastResult($Template = $script:Id, [bool]$Pending = $true, $Age = 60) {
        [pscustomobject]@{
            RowKey = 'DefenderDetectionRuleTemplate~1'; Status = 'Compliant'; PendingVerification = $Pending
            LastRemediated = "$([DateTimeOffset]::UtcNow.ToUnixTimeSeconds() - $Age)"
            Inheritance = ConvertTo-Json -Compress -Depth 5 -InputObject @(
                @{ templateName = 'Client security'; value = @{ defenderDetectionRuleTemplate = $script:Id }; effective = $false }
                @{ templateName = 'Tenant Override'; value = @{ defenderDetectionRuleTemplate = $Template }; effective = $true }
            )
        }
    }
    function Invoke-Run([bool]$Remediate, [switch]$Force) {
        $Item = @{ TenantFilter = $script:Tenant; Standard = 'DefenderDetectionRuleTemplate#1'; BaseName = 'DefenderDetectionRuleTemplate'; Variables = [pscustomobject]@{ defenderDetectionRuleTemplate = $script:Id }; Tiers = @(); AlertEnabled = $false; RemediateEnabled = $Remediate }
        Invoke-CIPPBaselineStandard -Item $Item -Mode 'run' -Force:$Force
    }
}

Describe 'Get-CIPPBaselineDefenderDetectionRuleTemplateState and its executor' {
    BeforeEach {
        $script:Rich = Get-Fixture 'rich'
        $script:TemplateRows = @()
        Set-Template (New-Template $script:Rich.sent)
        $script:WorkItems = @()
        $script:Capabilities = [pscustomobject]@{ MTP = $true }
        $script:Refusal = $null
        $script:RefuseType = $null
        $script:RefuseWith = $null
        $script:Collected = 0
        $script:LastResult = $null
        $script:Writes.Clear()
        Set-Cache @(New-Answer $script:Rich.answer)
    }
    AfterEach {
        $script:Reads | Should -Be 0 -Because 'the standard never reads Microsoft'
    }

    Context 'ownership and the round trip' {
        It 'creates a missing rule switched on, under cipp- plus the template id in lower case, and reads it back compliant' {
            Set-Template (New-Template $script:Rich.sent) $script:Id.ToUpperInvariant()
            Set-Cache @()
            $Prepared = Invoke-Hook $script:Id.ToUpperInvariant()
            (Get-Entry $Prepared).State | Should -Be 'Missing'
            $null = Invoke-Executor $Prepared
            $script:Writes.Count | Should -Be 1
            $Write = $script:Writes[0]
            $Write.type | Should -Be 'POST'
            $Write.uri | Should -BeExactly 'https://graph.microsoft.com/v1.0/security/rules/detectionRules'
            $Write.asApp | Should -BeTrue
            $Write.tenantid | Should -Be $script:Tenant
            $Write.body.id | Should -BeExactly $script:RuleId
            $Write.body.status | Should -BeExactly 'enabled'
            $Write.body.detectionAction.PSObject.Properties.Name | Should -Be @('alertTemplate')

            # What was sent is what the probe sent Microsoft: its answer to that body reads compliant.
            foreach ($Part in 'queryCondition', 'schedule') {
                ConvertTo-Canonical $Write.body.$Part | Should -BeExactly (ConvertTo-Canonical $script:Rich.sent.$Part)
            }
            $Write.body.displayName | Should -BeExactly $script:Rich.sent.displayName
            ConvertTo-Canonical $Write.body.detectionAction.alertTemplate | Should -BeExactly (ConvertTo-Canonical $script:Rich.sent.detectionAction.alertTemplate)

            Set-Cache @(New-Answer $script:Rich.answer)
            @((Invoke-Hook $script:Id.ToUpperInvariant()).Current.nonCompliantDetectionRules).Count | Should -Be 0
        }

        It 'reads a rule made from a published starting query compliant, whatever empty identifiers and lists Microsoft adds' {
            $Starter = Get-Fixture 'starter'
            Set-Template (New-Template $Starter.sent)
            Set-Cache @(New-Answer $Starter.answer)
            $Prepared = Invoke-Hook
            @($Prepared.Current.nonCompliantDetectionRules).Count | Should -Be 0
            $Prepared.Current.remediation | Should -BeNullOrEmpty
            (Invoke-Executor $Prepared).Changed | Should -BeFalse
            $script:Writes.Count | Should -Be 0
        }

        It 'reads <Fixture> compliant' -ForEach @(
            @{ Fixture = 'text-crlf' }
            @{ Fixture = 'empty-subtechniques' }
            @{ Fixture = 'rich' }
        ) {
            $Case = Get-Fixture $Fixture
            Set-Template (New-Template $Case.sent)
            Set-Cache @(New-Answer $Case.answer)
            @((Invoke-Hook).Current.nonCompliantDetectionRules).Count | Should -Be 0
        }

        It 'matches the rule id ignoring case' {
            $Answer = New-Answer $script:Rich.answer
            $Answer.id = $script:RuleId.ToUpperInvariant()
            Set-Cache @($Answer)
            @((Invoke-Hook).Current.nonCompliantDetectionRules).Count | Should -Be 0
        }

        It 'never touches a rule with another id' {
            $Other = New-Answer $script:Rich.answer
            $Other.id = '417'
            $Other.displayName = 'Made in the portal'
            $Other.detectionAction.alertTemplate.title = 'Made in the portal'
            $Other.queryCondition.queryText = 'EmailEvents'
            Set-Cache @($Other)
            $Prepared = Invoke-Hook
            (Get-Entry $Prepared).State | Should -Be 'Missing'
            $null = Invoke-Executor $Prepared
            $script:Writes.uri | Should -BeExactly 'https://graph.microsoft.com/v1.0/security/rules/detectionRules'
        }
    }

    Context 'the compare' {
        It 'reads a query compliant after <Change>' -ForEach @(
            @{ Change = 'Windows line endings'; Apply = { param($Q) $Q.Replace("`n", "`r`n") } }
            @{ Change = 'spaces at the end of lines'; Apply = { param($Q) $Q.Replace("`n", "  `t`n") } }
            @{ Change = 'blank lines before and after'; Apply = { param($Q) "`n  `n$Q`n`n" } }
            @{ Change = 'a byte order mark'; Apply = { param($Q) "$([char]0xFEFF)$Q" } }
        ) {
            $Template = New-Template $script:Rich.sent
            $Template.queryText = "EmailEvents`n| where Subject == `"never matches 7f3a`"`n| project Timestamp, ReportId, RecipientEmailAddress, SenderFromAddress, NetworkMessageId"
            Set-Template $Template
            $Answer = New-Answer $script:Rich.answer
            $Answer.queryCondition.queryText = & $Apply $Template.queryText
            Set-Cache @($Answer)
            @((Invoke-Hook).Current.nonCompliantDetectionRules).Count | Should -Be 0
        }

        It 'reports a change of letter case in the query as drift' {
            $Answer = New-Answer $script:Rich.answer
            $Answer.queryCondition.queryText = $Answer.queryCondition.queryText.Replace('never matches', 'Never matches')
            Set-Cache @($Answer)
            Get-Fields (Invoke-Hook) | Should -Be @('query')
        }

        It 'reports an invisible character in the query as drift' {
            $Answer = New-Answer $script:Rich.answer
            $Answer.queryCondition.queryText = $Answer.queryCondition.queryText.Replace('never matches', "never$([char]0x200B) matches")
            Set-Cache @($Answer)
            Get-Fields (Invoke-Hook) | Should -Be @('query')
        }

        It 'reports a change inside a line of the query as drift' {
            $Answer = New-Answer $script:Rich.answer
            $Answer.queryCondition.queryText = $Answer.queryCondition.queryText.Replace('Subject ==', 'Subject  ==')
            Set-Cache @($Answer)
            Get-Fields (Invoke-Hook) | Should -Be @('query')
        }

        It 'reads PT24H and P1D as the same frequency' {
            $Template = New-Template $script:Rich.sent
            $Template.frequency = 'P1D'
            Set-Template $Template
            $Answer = New-Answer $script:Rich.answer
            $Answer.schedule.frequency = 'PT24H'
            Set-Cache @($Answer)
            @((Invoke-Hook).Current.nonCompliantDetectionRules).Count | Should -Be 0
        }

        It 'ignores trailing spaces in <Part>, and treats missing recommended actions as empty' -ForEach @(
            @{ Part = 'the name'; Apply = { param($R) $R.displayName += '  ' } }
            @{ Part = 'the alert title'; Apply = { param($R) $R.detectionAction.alertTemplate.title += ' ' } }
            @{ Part = 'the alert description'; Apply = { param($R) $R.detectionAction.alertTemplate.description += '   ' } }
            @{ Part = 'the recommended actions'; Apply = { param($R) $R.detectionAction.alertTemplate.recommendedActions += "  `n" } }
        ) {
            $Answer = New-Answer $script:Rich.answer
            & $Apply $Answer
            Set-Cache @($Answer)
            @((Invoke-Hook).Current.nonCompliantDetectionRules).Count | Should -Be 0
        }

        It 'names <Field> as the part that differs' -ForEach @(
            @{ Field = 'name'; Apply = { param($R) $R.displayName = 'probe patch' } }
            @{ Field = 'alert title'; Apply = { param($R) $R.detectionAction.alertTemplate.title = 'Changed' } }
            @{ Field = 'alert description'; Apply = { param($R) $R.detectionAction.alertTemplate.description = 'Changed' } }
            @{ Field = 'recommended actions'; Apply = { param($R) $R.detectionAction.alertTemplate.recommendedActions = $null } }
            @{ Field = 'severity'; Apply = { param($R) $R.detectionAction.alertTemplate.severity = 'high' } }
            @{ Field = 'how often it runs'; Apply = { param($R) $R.schedule.frequency = 'PT3H' } }
            @{ Field = 'tactics and techniques'; Apply = { param($R) $R.detectionAction.alertTemplate.tactics[0].techniques[0].subTechniques = @() } }
            @{ Field = 'entity mappings'; Apply = { param($R) $R.detectionAction.alertTemplate.entityMappings.mailboxes = @() } }
            @{ Field = 'custom details'; Apply = { param($R) $R.detectionAction.alertTemplate.customDetails.Sender = 'RecipientEmailAddress' } }
        ) {
            $Answer = New-Answer $script:Rich.answer
            & $Apply $Answer
            Set-Cache @($Answer)
            $Prepared = Invoke-Hook
            (Get-Entry $Prepared).State | Should -Be 'Drift'
            Get-Fields $Prepared | Should -Be @($Field)
        }

        It 'does not care about the order of tactics, techniques or mapped entities' {
            $Template = New-Template $script:Rich.sent
            $Template.tactics = @(
                [pscustomobject]@{ tactic = 'Persistence'; techniques = @([pscustomobject]@{ technique = 'T1098'; subTechniques = @('T1098.005', 'T1098.001') }, [pscustomobject]@{ technique = 'T1136' }) }
                [pscustomobject]@{ tactic = 'Execution'; techniques = @() }
            )
            $Template.entityMappings = [pscustomobject]@{ mailboxes = @([pscustomobject]@{ primaryAddressColumn = 'RecipientEmailAddress' }, [pscustomobject]@{ primaryAddressColumn = 'SenderFromAddress' }) }
            Set-Template $Template
            $Answer = New-Answer $script:Rich.answer
            $Answer.detectionAction.alertTemplate.tactics = @(
                [pscustomobject]@{ tactic = 'Execution'; techniques = @() }
                [pscustomobject]@{ tactic = 'Persistence'; techniques = @([pscustomobject]@{ technique = 'T1136'; subTechniques = @() }, [pscustomobject]@{ technique = 'T1098'; subTechniques = @('T1098.001', 'T1098.005') }) }
            )
            $Answer.detectionAction.alertTemplate.entityMappings.mailboxes = @([pscustomobject]@{ primaryAddressColumn = 'SenderFromAddress' }, [pscustomobject]@{ primaryAddressColumn = 'RecipientEmailAddress' })
            $Answer.detectionAction.alertTemplate.entityMappings.mailMessages = @()
            Set-Cache @($Answer)
            @((Invoke-Hook).Current.nonCompliantDetectionRules).Count | Should -Be 0
        }

        It 'grades custom details only when the template has some, and never lists a long query' {
            $Template = New-Template $script:Rich.sent
            $Template.PSObject.Properties.Remove('customDetails')
            Set-Template $Template
            @((Invoke-Hook).Current.nonCompliantDetectionRules).Count | Should -Be 0
            $Answer = New-Answer $script:Rich.answer
            $Answer.queryCondition.queryText = 'EmailEvents'
            Set-Cache @($Answer)
            $Prepared = Invoke-Hook
            Get-Fields $Prepared | Should -Be @('query')
            ConvertTo-Json $Prepared.Current.nonCompliantDetectionRules -Depth 5 | Should -Not -BeLike '*EmailEvents*'
        }
    }

    Context 'writing the difference' {
        It 'sends one PATCH with the whole template and no response actions, and no device scope unless the rule has one' {
            $Answer = New-Answer $script:Rich.answer
            $Answer.queryCondition.queryText = 'EmailEvents'
            Set-Cache @($Answer)
            $null = Invoke-Executor (Invoke-Hook)
            $script:Writes.Count | Should -Be 1
            $Write = $script:Writes[0]
            $Write.type | Should -Be 'PATCH'
            $Write.uri | Should -BeExactly "https://graph.microsoft.com/v1.0/security/rules/detectionRules/$($script:RuleId)"
            $Write.body.PSObject.Properties.Name | Should -Be @('displayName', 'status', 'queryCondition', 'schedule', 'detectionAction')
            $Write.body.queryCondition.queryText | Should -BeExactly $script:Rich.sent.queryCondition.queryText
            $Write.raw | Should -BeLike '*"automatedActions":{}*'
            $Write.body.detectionAction.PSObject.Properties.Name | Should -Not -Contain 'organizationalScope'
        }

        It 'removes a response action added to the rule with automatedActions {}, and reads Microsoft''s answer to that compliant' {
            $Case = Get-Fixture 'response-action'
            $Alert = $Case.cleared.detectionAction.alertTemplate
            Set-Template ([pscustomobject]@{ displayName = $Case.cleared.displayName; alertTitle = $Alert.title; alertDescription = $Alert.description; severity = $Alert.severity; frequency = $Case.cleared.schedule.frequency; queryText = $Case.cleared.queryCondition.queryText; tactics = $Alert.tactics; entityMappings = $Alert.entityMappings })
            $Added = New-Answer $Case.answer
            # The probe changed the query and severity between these two answers.
            $Added.queryCondition = $Case.cleared.queryCondition
            $Added.detectionAction.alertTemplate.severity = $Alert.severity
            Set-Cache @($Added)
            $Prepared = Invoke-Hook
            Get-Fields $Prepared | Should -Be @('response actions')
            $null = Invoke-Executor $Prepared
            $script:Writes[0].raw | Should -BeLike '*"automatedActions":{}*'
            Set-Cache @(New-Answer $Case.cleared)
            @((Invoke-Hook).Current.nonCompliantDetectionRules).Count | Should -Be 0
        }

        It 'removes a device scope added to the rule' {
            $Answer = New-Answer $script:Rich.answer
            $Answer.detectionAction.organizationalScope = [pscustomobject]@{ deviceGroups = @('Servers') }
            Set-Cache @($Answer)
            $Prepared = Invoke-Hook
            Get-Fields $Prepared | Should -Be @('device scope')
            $null = Invoke-Executor $Prepared
            $script:Writes[0].raw | Should -BeLike '*"organizationalScope":{"deviceGroups":`[`]}*'
        }

        It 'sends empty recommended actions as an empty string, which empties them' {
            $Template = New-Template $script:Rich.sent
            $Template.PSObject.Properties.Remove('recommendedActions')
            Set-Template $Template
            $Prepared = Invoke-Hook
            Get-Fields $Prepared | Should -Be @('recommended actions')
            $null = Invoke-Executor $Prepared
            $script:Writes[0].raw | Should -BeLike '*"recommendedActions":""*'
        }

        It 'sends percent signs as \u0025, so no CIPP variable is filled into the query' {
            $Template = New-Template $script:Rich.sent
            $Template.queryText = 'EmailEvents | where Subject has "%tenantid%" or Url has "%20" | project Timestamp, ReportId, RecipientEmailAddress'
            Set-Template $Template
            Set-Cache @()
            $null = Invoke-Executor (Invoke-Hook)
            $script:Writes[0].raw | Should -Not -BeLike '*%*'
            $script:Writes[0].raw | Should -BeLike '*\u0025tenantid\u0025*'
            $script:Writes[0].body.queryCondition.queryText | Should -BeExactly $Template.queryText
        }

        It 'switches a rule a person switched off back on' {
            Set-Cache @(New-Answer $script:Rich.answer 'disabled')
            $Prepared = Invoke-Hook
            Get-Fields $Prepared | Should -Be @('switched off')
            $null = Invoke-Executor $Prepared
            $script:Writes[0].type | Should -Be 'PATCH'
            $script:Writes[0].body.status | Should -BeExactly 'enabled'
        }

        It 'leaves a rule Microsoft switched off with an unchanged definition off, and says why' {
            Set-Cache @(New-Answer $script:Rich.answer 'autoDisabled')
            $Prepared = Invoke-Hook
            (Get-Entry $Prepared).State | Should -Be 'Switched off by Microsoft'
            $Prepared.Current.remediation | Should -BeNullOrEmpty
            { Invoke-Executor $Prepared } | Should -Throw '*Microsoft switched this rule off*'
            $script:Writes.Count | Should -Be 0
        }

        It 'updates and switches on a rule Microsoft switched off once the definition changes' {
            $Answer = New-Answer $script:Rich.answer 'autoDisabled'
            $Answer.queryCondition.queryText = 'EmailEvents'
            Set-Cache @($Answer)
            $Prepared = Invoke-Hook
            Get-Fields $Prepared | Should -Be @('query', 'switched off by Microsoft')
            $null = Invoke-Executor $Prepared
            $script:Writes[0].body.status | Should -BeExactly 'enabled'
            $script:Writes[0].body.queryCondition.queryText | Should -BeExactly $script:Rich.sent.queryCondition.queryText
        }
    }

    Context 'clashes' {
        It 'reports another rule with the same <What> as a conflict and writes nothing' -ForEach @(
            @{ What = 'name, in another case'; Apply = { param($R) $R.displayName = $R.displayName.ToUpperInvariant(); $R.detectionAction.alertTemplate.title = 'Something else' } }
            @{ What = 'alert title'; Apply = { param($R) $R.displayName = 'Something else'; $R.detectionAction.alertTemplate.title = 'PROBE PATCH' } }
        ) {
            $Other = New-Answer $script:Rich.answer
            $Other.id = 'portal-rule'
            & $Apply $Other
            Set-Cache @($Other)
            $Prepared = Invoke-Hook
            (Get-Entry $Prepared).State | Should -Be 'Conflict'
            (Get-Entry $Prepared).Reason | Should -BeLike "Another rule in $($script:Tenant), '$($Other.displayName)' has the same*"
            { Invoke-Executor $Prepared } | Should -Throw "*writes nothing*"
            $script:Writes.Count | Should -Be 0
        }

        It 'writes nothing to its own rule either while another rule clashes' {
            $Mine = New-Answer $script:Rich.answer
            $Mine.queryCondition.queryText = 'EmailEvents'
            $Other = New-Answer $script:Rich.answer
            $Other.id = 'portal-rule'
            Set-Cache @($Mine, $Other)
            $Prepared = Invoke-Hook
            (Get-Entry $Prepared).State | Should -Be 'Conflict'
            { Invoke-Executor $Prepared } | Should -Throw
            $script:Writes.Count | Should -Be 0
        }

        It 'refuses two templates with the same <What> that this tenant''s baselines both apply' -ForEach @(
            @{ What = 'name'; Apply = { param($T) $T.alertTitle = 'Another title' } }
            @{ What = 'alert title'; Apply = { param($T) $T.displayName = 'Another name' } }
        ) {
            $Twin = New-Template $script:Rich.sent
            & $Apply $Twin
            Set-Template $Twin 'f0000000-0000-4000-8000-000000000002'
            $script:WorkItems = @([pscustomobject]@{ BaseName = 'DefenderDetectionRuleTemplate'; Variables = [pscustomobject]@{ defenderDetectionRuleTemplate = 'f0000000-0000-4000-8000-000000000002' } })
            $Prepared = Invoke-Hook
            $Prepared.Current | Should -BeNullOrEmpty
            $Prepared.ConfigError | Should -BeTrue
            $Prepared.NoDataReason | Should -BeLike '*same name or alert title*'
        }

        It 'grades a template whose twin no baseline of this tenant applies' {
            Set-Template (New-Template $script:Rich.sent) 'f0000000-0000-4000-8000-000000000002'
            @((Invoke-Hook).Current.nonCompliantDetectionRules).Count | Should -Be 0
        }
    }

    Context 'unknown is never missing' {
        It 'gives a reason, not a missing rule, when <Case>' -ForEach @(
            @{ Case = 'the custom detections were never collected'; Set = { $script:CacheRows = @() } }
            @{ Case = 'the count does not match the rows'; Set = { $script:CacheRows[0].DataCount = 5 } }
            @{ Case = 'the count row is missing'; Set = { $script:CacheRows = @($script:CacheRows[1]) } }
            @{ Case = 'a row cannot be read'; Set = { $script:CacheRows[1].Data = '{"id":' } }
            @{ Case = 'the rows were collected before CIPP kept these fields'; Set = { $script:CacheRows[1].Data = '{"id":"x","displayName":"Other"}' } }
        ) {
            & $Set
            $Prepared = Invoke-Hook
            $Prepared.Current | Should -BeNullOrEmpty
            $Prepared.NoDataReason | Should -Not -BeNullOrEmpty
            $Prepared.ConfigError | Should -BeNullOrEmpty
        }

        It 'says a deleted template no longer exists' {
            (Invoke-Hook 'f0000000-0000-4000-8000-000000000009').NoDataReason | Should -BeLike '*no longer exists*'
        }

        It 'is a configuration error when <Case>' -ForEach @(
            @{ Case = 'no template is picked'; Reference = ' '; Set = { } }
            @{ Case = 'the template was deleted'; Reference = 'f0000000-0000-4000-8000-000000000009'; Set = { } }
            @{ Case = 'the template is not one Microsoft would take'; Reference = '4e378273-4c34-4ff9-9d07-5bf1cb13fbb0'; Set = { $T = New-Template $script:Rich.sent; $T.frequency = 'PT2H'; Set-Template $T } }
        ) {
            & $Set
            $Prepared = Invoke-Hook $Reference
            $Prepared.Current | Should -BeNullOrEmpty
            $Prepared.ConfigError | Should -BeTrue
        }

        It 'makes the executor write nothing without a graded state' {
            { Invoke-CIPPBaselineDefenderDetectionRuleTemplate -Remediate $null -TenantFilter $script:Tenant -Current $null } | Should -Throw '*Nothing was written*'
            $script:Writes.Count | Should -Be 0
        }
    }

    Context 'Microsoft''s refusals' {
        It 'turns <Case> into one sentence' -ForEach @(
            @{ Case = 'an unknown table'; Error = 'noSuchTable'; Expected = 'This tenant has no table NoSuchTable, so the rule cannot run here: the licence or the connector that fills it is missing.' }
            @{ Case = 'a missing permission'; Error = 'noPermission'; Expected = "CIPP can't manage this tenant's custom detections yet. Refresh the tenant's permissions (CPV), then try again. A new permission can take up to an hour to work." }
            @{ Case = 'a syntax error'; Error = 'syntax'; Expected = "The query contains syntax errors: Missing expression at line 2, column 64 near '|'. Fix syntax errors in your query." }
            @{ Case = 'an unknown column'; Error = 'unknownColumn'; Expected = "The query has a semantic error: 'where' operator: Failed to resolve column or scalar expression named 'NoSuchColumn'. Fix semantic errors in your query." }
        ) {
            Set-Cache @()
            $script:Refusal = (Get-Fixture 'errors').$Error.message
            { Invoke-Executor (Invoke-Hook) } | Should -Throw -ExpectedMessage "Custom detection '$($script:Rich.sent.displayName)' was not created in $($script:Tenant). $Expected"
        }
    }

    Context 'a create refused as a duplicate' {
        BeforeEach { Set-Cache @() }

        It 'sends only the create when Microsoft takes it' {
            $null = Invoke-Executor (Invoke-Hook)
            $script:Writes.type | Should -Be @('POST')
        }

        It 'updates this template''s own rule, which the list did not show yet' {
            $script:RefuseType = 'POST'
            $script:RefuseWith = (Get-Fixture 'errors').sameId.message
            Mock Write-LogMessage {}
            $null = Invoke-Executor (Invoke-Hook)
            $script:Writes.type | Should -Be @('POST', 'PATCH')
            $Patch = $script:Writes[1]
            $Patch.uri | Should -BeExactly "https://graph.microsoft.com/v1.0/security/rules/detectionRules/$($script:RuleId)"
            $Patch.body.PSObject.Properties.Name | Should -Be @('displayName', 'status', 'queryCondition', 'schedule', 'detectionAction')
            ConvertTo-Canonical $Patch.body.detectionAction.alertTemplate | Should -BeExactly (ConvertTo-Canonical $script:Writes[0].body.detectionAction.alertTemplate)
            $Patch.raw | Should -BeLike '*"automatedActions":{}*'
            Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $Sev -eq 'Info' -and $message -like 'Updated Defender custom detection*' }
        }

        It 'reports the clash when that update is refused too' {
            $script:Refusal = (Get-Fixture 'errors').sameId.message
            { Invoke-Executor (Invoke-Hook) } | Should -Throw -ExpectedMessage "Custom detection '$($script:Rich.sent.displayName)' was not created in $($script:Tenant). A rule with that ID, name or alert title exists already in $($script:Tenant). Sync the Defender Custom Detections data and run the baseline again."
            $script:Writes.type | Should -Be @('POST', 'PATCH')
        }

        It 'tries no update for any other refusal' {
            $script:Refusal = (Get-Fixture 'errors').noSuchTable.message
            { Invoke-Executor (Invoke-Hook) } | Should -Throw '*no table NoSuchTable*'
            $script:Writes.type | Should -Be @('POST')
        }
    }

    Context 'through the engine' {
        It 'reads compliant, and a forced run writes nothing' {
            (Invoke-Run -Remediate $true -Force).Outcome | Should -Be 'Compliant'
            $script:Writes.Count | Should -Be 0
        }

        It 'reports drift without writing when fixing is off' {
            Set-Cache @(New-Answer $script:Rich.answer 'disabled')
            (Invoke-Run -Remediate $false).Outcome | Should -Be 'Drift'
            $script:Writes.Count | Should -Be 0
        }

        It 'creates the missing rule when fixing is on' {
            Set-Cache @()
            $Result = Invoke-Run -Remediate $true
            $Result.Outcome | Should -Be 'Remediated'
            $script:Writes.type | Should -Be 'POST'
        }

        It 'does not report or write a rule again when the list misses it right after the write, picked in a <Case>' -ForEach @(
            @{ Case = 'baseline'; Option = $false }
            @{ Case = 'tenant override, which stores the picked option'; Option = $true }
        ) {
            Set-Cache @()
            $script:LastResult = New-LastResult -Template ($Option ? @{ label = 'Picked'; value = $script:Id } : $script:Id)
            (Invoke-Run $true -Force).Outcome | Should -Be 'Compliant'
            $script:Writes.Count | Should -Be 0
        }

        It 'reports a missing rule when <Case>' -ForEach @(
            @{ Case = 'the write was confirmed before'; Row = @{ Pending = $false } }
            @{ Case = 'the write is over an hour old'; Row = @{ Age = 3700 } }
            @{ Case = 'the write was for another template under the same standard, as in a copied stage'; Row = @{ Template = '272eece7-aeec-48f0-a410-6a04320fad8c' } }
        ) {
            Set-Cache @()
            $script:LastResult = New-LastResult @Row
            (Invoke-Run $false).Outcome | Should -Be 'Drift'
        }

        It 'still reports a changed rule right after a write' {
            Set-Cache @(New-Answer $script:Rich.answer 'disabled')
            $script:LastResult = New-LastResult
            (Invoke-Run $false).Outcome | Should -Be 'Drift'
        }

        It 'shows a conflict as an error that names the other rule, and writes nothing' {
            $Other = New-Answer $script:Rich.answer
            $Other.id = 'portal-rule'
            Set-Cache @($Other)
            (Invoke-Run -Remediate $true).Outcome | Should -Be 'Error'
            $script:Detail | Should -BeLike "*'$($Other.displayName)'*"
            $script:Writes.Count | Should -Be 0
        }

        It 'never runs the executor when the cache cannot be read' {
            $script:CacheRows = @()
            $Result = Invoke-Run -Remediate $true
            $Result.Outcome | Should -Be 'Error'
            $script:Detail | Should -BeLike '*has not read the custom detections of contoso.onmicrosoft.com*'
            $script:Writes.Count | Should -Be 0
            $script:Collected | Should -Be 1
        }

        It 'shows Microsoft''s refusal on the row' {
            Set-Cache @()
            $script:Refusal = (Get-Fixture 'errors').noSuchTable.message
            (Invoke-Run -Remediate $true).Outcome | Should -Be 'Error'
            $script:Detail | Should -BeLike '*This tenant has no table NoSuchTable*'
        }

        It 'runs on a tenant that has only <Plan>' -ForEach @(
            @{ Plan = 'MTP' }
            @{ Plan = 'WINDEFATP' }
            @{ Plan = 'THREAT_INTELLIGENCE' }
            @{ Plan = 'ATA' }
            @{ Plan = 'ADALLOM_S_STANDALONE' }
        ) {
            $script:Capabilities = [pscustomobject]@{ $Plan = $true }
            (Invoke-Run -Remediate $false).Outcome | Should -Be 'Compliant'
        }

        It 'skips a tenant without any of the five plans, without reading the cache' {
            $script:Capabilities = [pscustomobject]@{ EXCHANGE_S_ENTERPRISE = $true; MDE_SMB = $true }
            (Invoke-Run -Remediate $true).Outcome | Should -Be 'Skipped-License'
            $script:Writes.Count | Should -Be 0
        }
    }
}

Describe 'Resolve-CIPPDefenderDetectionRuleTemplate' {
    BeforeEach {
        $script:Good = New-Template (Get-Fixture 'starter').sent
    }

    It 'keeps only what carries a value' {
        $script:Good.entityMappings = [pscustomobject]@{ hosts = @(); accounts = @([pscustomobject]@{ aadUserIdColumn = 'AccountObjectId'; sidColumn = '' }, [pscustomobject]@{ sidColumn = '' }) }
        $Clean = Resolve-CIPPDefenderDetectionRuleTemplate -Template $script:Good
        ConvertTo-Json $Clean.entityMappings -Depth 5 -Compress | Should -BeExactly '{"accounts":[{"aadUserIdColumn":"AccountObjectId"}]}'
        $Clean.PSObject.Properties.Name | Should -Not -Contain 'customDetails'
    }

    It 'refuses <Case>' -ForEach @(
        @{ Case = 'no name'; Apply = { param($T) $T.displayName = ' ' }; Message = '*needs a name*' }
        @{ Case = 'no alert title'; Apply = { param($T) $T.alertTitle = $null }; Message = '*needs an alert title*' }
        @{ Case = 'no alert description'; Apply = { param($T) $T.alertDescription = '' }; Message = '*needs an alert description*' }
        @{ Case = 'no query'; Apply = { param($T) $T.queryText = "`n " }; Message = '*needs a query*' }
        @{ Case = 'a query without ReportId'; Apply = { param($T) $T.queryText = $T.queryText.Replace('ReportId', 'Other') }; Message = '*must return Timestamp and ReportId*' }
        @{ Case = 'a query without Timestamp'; Apply = { param($T) $T.queryText = $T.queryText.Replace('Timestamp', 'Other') }; Message = '*must return Timestamp and ReportId*' }
        @{ Case = 'a project that leaves out ReportId'; Apply = { param($T) $T.queryText = 'DeviceProcessEvents | project Timestamp, DeviceId'; $T.entityMappings = [pscustomobject]@{ hosts = @([pscustomobject]@{ deviceIdColumn = 'DeviceId' }) } }; Message = '*must return Timestamp and ReportId*' }
        @{ Case = 'a count by device'; Apply = { param($T) $T.queryText = 'DeviceProcessEvents | summarize count() by DeviceId'; $T.entityMappings = [pscustomobject]@{ hosts = @([pscustomobject]@{ deviceIdColumn = 'DeviceId' }) } }; Message = '*must return Timestamp and ReportId*' }
        @{ Case = 'a project after an arg_max that kept every column'; Apply = { param($T) $T.queryText = 'DeviceProcessEvents | summarize arg_max(Timestamp, *) by DeviceId | project DeviceId'; $T.entityMappings = [pscustomobject]@{ hosts = @([pscustomobject]@{ deviceIdColumn = 'DeviceId' }) } }; Message = '*must return Timestamp and ReportId*' }
        @{ Case = 'a project before a semicolon inside a string'; Apply = { param($T) $T.queryText = 'DeviceProcessEvents | project DeviceId | where DeviceId != "a;b"'; $T.entityMappings = [pscustomobject]@{ hosts = @([pscustomobject]@{ deviceIdColumn = 'DeviceId' }) } }; Message = '*must return Timestamp and ReportId*' }
        @{ Case = 'a project in the statement before a trailing semicolon'; Apply = { param($T) $T.queryText = "DeviceProcessEvents | project DeviceId;`n// done"; $T.entityMappings = [pscustomobject]@{ hosts = @([pscustomobject]@{ deviceIdColumn = 'DeviceId' }) } }; Message = '*must return Timestamp and ReportId*' }
        @{ Case = 'another frequency'; Apply = { param($T) $T.frequency = 'PT2H' }; Message = "*'PT2H' is not one of*" }
        @{ Case = 'PT24H'; Apply = { param($T) $T.frequency = 'PT24H' }; Message = "*'PT24H' is not one of*" }
        @{ Case = 'another severity'; Apply = { param($T) $T.severity = 'critical' }; Message = '*severity must be*' }
        @{ Case = 'no tactic'; Apply = { param($T) $T.tactics = @() }; Message = '*at least one MITRE*' }
        @{ Case = 'a tactic in another spelling'; Apply = { param($T) $T.tactics[0].tactic = 'privilegeEscalation' }; Message = "*'privilegeEscalation' is not a tactic*" }
        @{ Case = 'a tactic twice'; Apply = { param($T) $T.tactics = @($T.tactics[0], $T.tactics[0]) }; Message = '*listed twice*' }
        @{ Case = 'a technique that is not an id'; Apply = { param($T) $T.tactics[0].techniques[0].technique = 'Account Manipulation' }; Message = '*is not a technique ID*' }
        @{ Case = 'a sub-technique of another technique'; Apply = { param($T) $T.tactics[0].techniques[0].subTechniques = @('T1114.003') }; Message = '*not a sub-technique of T1098*' }
        @{ Case = 'no entity mapping'; Apply = { param($T) $T.entityMappings = [pscustomobject]@{ accounts = @() } }; Message = '*Map at least one entity*' }
        @{ Case = 'an unknown entity type'; Apply = { param($T) $T.entityMappings = [pscustomobject]@{ users = @([pscustomobject]@{ nameColumn = 'Actor' }) } }; Message = "*'users' is not an entity type*" }
        @{ Case = 'a mapped column the query does not name'; Apply = { param($T) $T.entityMappings = [pscustomobject]@{ accounts = @([pscustomobject]@{ aadUserIdColumn = 'accountobjectid' }) } }; Message = '*None of the mapped columns*' }
        @{ Case = 'four placeholders'; Apply = { param($T) $T.alertTitle = '{{Actor}} gave {{RoleName}}'; $T.alertDescription = '{{AccountUpn}} from {{IPAddress}}' }; Message = '*hold 4 {{column}} placeholders*' }
        @{ Case = 'response actions'; Apply = { param($T) $T | Add-Member automatedActions ([pscustomobject]@{ disableUsers = @([pscustomobject]@{ accountSidColumn = 'x' }) }) }; Message = '*raises alerts only*' }
        @{ Case = 'a device scope'; Apply = { param($T) $T | Add-Member organizationalScope ([pscustomobject]@{ deviceGroups = @('Servers') }) }; Message = '*raises alerts only*' }
        @{ Case = 'a comment in a near real time query'; Apply = { param($T) $T.frequency = 'PT0S'; $T.queryText = "$($T.queryText)`n// a note" }; Message = '*cannot hold comments*' }
    ) {
        & $Apply $script:Good
        { Resolve-CIPPDefenderDetectionRuleTemplate -Template $script:Good } | Should -Throw -ExpectedMessage $Message -ExceptionType ([System.ArgumentException])
    }

    It 'takes <Case>' -ForEach @(
        @{ Case = 'a summarize that keeps every column with arg_max'; Apply = { param($T) $T.queryText = 'DeviceProcessEvents | summarize count(), arg_max(Timestamp, *) by DeviceId'; $T.entityMappings = [pscustomobject]@{ hosts = @([pscustomobject]@{ deviceIdColumn = 'DeviceId' }) } } }
        @{ Case = 'a summarize that keeps every column with take_any'; Apply = { param($T) $T.queryText = 'DeviceProcessEvents | summarize take_any(*) by DeviceId'; $T.entityMappings = [pscustomobject]@{ hosts = @([pscustomobject]@{ deviceIdColumn = 'DeviceId' }) } } }
        @{ Case = 'three placeholders'; Apply = { param($T) $T.alertTitle = '{{Actor}} gave {{RoleName}}'; $T.alertDescription = '{{AccountUpn}} got a role' } }
        @{ Case = 'a plain query that picks no columns'; Apply = { param($T) $T.queryText = "DeviceProcessEvents`n| where FileName =~ `"x.exe`""; $T.entityMappings = [pscustomobject]@{ hosts = @([pscustomobject]@{ deviceIdColumn = 'DeviceId' }) } } }
        @{ Case = 'a let that projects, followed by a plain statement'; Apply = { param($T) $T.queryText = "let admins = IdentityInfo | where isnotempty(AssignedRoles) | project AccountUpn;`nDeviceLogonEvents`n| where AccountName in~ (admins)"; $T.entityMappings = [pscustomobject]@{ hosts = @([pscustomobject]@{ deviceIdColumn = 'DeviceId' }) } } }
        @{ Case = 'a project only inside a joined subquery'; Apply = { param($T) $T.queryText = "DeviceProcessEvents`n| join kind=inner (DeviceInfo | where isnotempty(OSPlatform) | project DeviceId) on DeviceId" ; $T.entityMappings = [pscustomobject]@{ hosts = @([pscustomobject]@{ deviceIdColumn = 'DeviceId' }) } } }
        @{ Case = 'project-away, which only drops the columns it names'; Apply = { param($T) $T.queryText = 'DeviceProcessEvents | project-away SHA1, MD5'; $T.entityMappings = [pscustomobject]@{ hosts = @([pscustomobject]@{ deviceIdColumn = 'DeviceId' }) } } }
        @{ Case = 'a project that is only in a comment'; Apply = { param($T) $T.queryText = "DeviceProcessEvents`n// | project DeviceName`n| where FileName =~ `"x.exe`""; $T.entityMappings = [pscustomobject]@{ hosts = @([pscustomobject]@{ deviceIdColumn = 'DeviceId' }) } } }
        @{ Case = 'a near real time query with // inside a string'; Apply = { param($T) $T.frequency = 'PT0S'; $T.queryText = 'CloudAppEvents | where RawEventData has "https://contoso.com" | project Timestamp, ReportId, AccountObjectId' } }
        @{ Case = 'a comment in a scheduled query'; Apply = { param($T) $T.queryText = "$($T.queryText)`n// a note" } }
        @{ Case = 'an empty set of response actions'; Apply = { param($T) $T | Add-Member automatedActions ([pscustomobject]@{ disableUsers = @() }) } }
        @{ Case = 'a severity in capitals, stored in lower case'; Apply = { param($T) $T.severity = 'Medium' } }
    ) {
        & $Apply $script:Good
        (Resolve-CIPPDefenderDetectionRuleTemplate -Template $script:Good).severity | Should -BeExactly 'medium'
    }

    It 'refuses a <What> another template uses, ignoring case' -ForEach @(
        @{ What = 'name'; Other = @{ displayName = 'PROBE STARTER: PRIVILEGED ENTRA ROLE ASSIGNED'; alertTitle = 'x' }; Message = '*already uses the name*' }
        @{ What = 'alert title'; Other = @{ displayName = 'Other'; alertTitle = 'probe starter: privileged entra role assigned ' }; Message = '*already uses the alert title*' }
    ) {
        { Resolve-CIPPDefenderDetectionRuleTemplate -Template $script:Good -Others @([pscustomobject]$Other) } | Should -Throw -ExpectedMessage $Message
    }
}
