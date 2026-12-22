# Pester tests for Invoke-AddAutoSensitivityLabelPolicyTemplate: capture of a tenant's auto-labeling policy, and hand-written templates

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $script:EndpointFile = Join-Path $RepoRoot 'Modules/CIPPHTTP/Public/Entrypoints/HTTP Functions/Security/Compliance-SensitivityLabel/Invoke-AddAutoSensitivityLabelPolicyTemplate.ps1'
    $script:Fixture = Get-Content (Join-Path $RepoRoot 'Tests/Security/Fixtures/AutoSensitivityLabelReads.json') -Raw
    $script:Expected = Get-Content (Join-Path $RepoRoot 'Tests/Security/Fixtures/AutoSensitivityLabelExpectedTemplates.json') -Raw

    ([PSObject].Assembly.GetType('System.Management.Automation.TypeAccelerators')).GetMethod('Add').Invoke(
        $null, @('HttpStatusCode', [System.Net.HttpStatusCode]))

    class HttpResponseContext {
        [int]$StatusCode
        [object]$Body
    }

    $script:Logs = [System.Collections.Generic.List[object]]::new()
    function Write-LogMessage { param($headers, $API, $tenant, $message, $Sev, $LogData) $script:Logs.Add([pscustomobject]@{ Sev = $Sev; tenant = $tenant; message = $message }) }
    function Get-CippException { param($Exception) [pscustomobject]@{ NormalizedError = "$($Exception.Exception.Message)" } }
    function Test-CippTemplateWriteAccess { param($Permission, $PartitionKey, $RowKey) $script:WriteAccess }
    function Get-CippTable { param($tablename) @{ TableName = $tablename } }
    function Get-CIPPAzDataTableEntity {
        [CmdletBinding()]
        param($TableName, $Filter, $Property)
        if ($script:TableReadFails) { Write-Error 'The table could not be read.'; return }
        $script:StoredRows
    }
    function Add-CIPPAzDataTableEntity { param($TableName, $Entity, [switch]$Force) $script:Saved.Add($Entity) }
    function New-ExoRequest {
        [CmdletBinding()]
        param($tenantid, $cmdlet, $cmdParams, [switch]$Compliance, $useSystemMailbox)
        $script:Calls.Add([pscustomobject]@{ tenantid = $tenantid; cmdlet = $cmdlet; cmdParams = $cmdParams })
        if ($script:FailOn -eq $cmdlet) {
            if ($script:FailMode -eq 'WriteError') { Write-Error 'Failed to get the Compliance URL for contoso.onmicrosoft.com, invalid URL - check the Anchor and try again.'; return }
            throw 'The request was refused by Microsoft.'
        }
        switch ($cmdlet) {
            'Get-Label' { $script:Labels }
            'Get-AutoSensitivityLabelPolicy' {
                $Policy = $script:PolicyByGuid["$($cmdParams.Identity)"]
                if (-not $Policy) { throw "Ex6F9304|Microsoft.Exchange.Configuration.Tasks.ManagementObjectNotFoundException|The operation couldn't be performed because object '$($cmdParams.Identity)' couldn't be found on 'FfoConfigurationSession'." }
                $Policy
            }
            'Get-AutoSensitivityLabelRule' { $script:RulesByGuid["$($cmdParams.Policy)"] }
        }
    }
    Add-Type -Path (Join-Path $RepoRoot 'Shared/CIPPSharp/bin/CIPPSharp.dll') -ErrorAction SilentlyContinue
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Get-CippErrorStatusCode.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Compare-CIPPAutoSensitivityLabelPolicy.ps1')
    . $script:EndpointFile

    function Get-Rule($Name) { foreach ($Rule in @($script:Rules.Portal)) { if ($Rule.Name -eq $Name) { return $Rule } } }
    function Get-Label($DisplayName) { foreach ($Label in $script:Labels) { if ($Label.DisplayName -eq $DisplayName) { return $Label } } }
    function Edit-AdvancedRule($Rule, $Json) { $Rule.AdvancedRule = $Json }
    function Invoke-Add([hashtable]$Body) {
        $Request = [pscustomobject]@{
            Params  = @{ CIPPEndpoint = 'AddAutoSensitivityLabelPolicyTemplate' }
            Headers = @{}
            Query   = [pscustomobject]@{}
            Body    = [pscustomobject]$Body
        }
        Invoke-AddAutoSensitivityLabelPolicyTemplate -Request $Request -TriggerMetadata $null
    }
    function Invoke-Capture($Policy) { Invoke-Add @{ tenantFilter = 'contoso.onmicrosoft.com'; Guid = $script:Policies.$Policy.Guid } }
    function Get-SavedTemplate { $script:Saved[0].JSON | ConvertFrom-Json }
    function ConvertTo-Canonical($Value) { $Value | ConvertTo-Json -Depth 100 -Compress }
    function Get-SavedCondition($RuleName) {
        foreach ($Rule in (Get-SavedTemplate).Rules) { if ($Rule.Name -eq $RuleName) { return $Rule.AdvancedRule.Condition } }
    }
    $script:HealthcareId = 'dcbada08-65bf-4561-b140-25d8fee4d143'
}

Describe 'Invoke-AddAutoSensitivityLabelPolicyTemplate' {
    BeforeEach {
        $Reads = $script:Fixture | ConvertFrom-Json
        $script:Labels = $Reads.Labels
        $script:Policies = $Reads.Policies
        $script:Rules = $Reads.Rules
        $script:PolicyByGuid = @{}
        $script:RulesByGuid = @{}
        foreach ($Key in 'Portal', 'Flat', 'Emails') {
            $script:PolicyByGuid[$script:Policies.$Key.Guid] = $script:Policies.$Key
            $script:RulesByGuid[$script:Policies.$Key.Guid] = $script:Rules.$Key
        }
        $script:Calls = [System.Collections.Generic.List[object]]::new()
        $script:Saved = [System.Collections.Generic.List[object]]::new()
        $script:Logs.Clear()
        $script:StoredRows = @()
        $script:TableReadFails = $false
        $script:FailOn = $null
        $script:FailMode = 'Throw'
        $script:WriteAccess = $true
    }

    Context 'capture' {
        It 'reads the labels, then the policy and its rules by GUID, and stores the template in its own partition' {
            $Response = Invoke-Capture 'Portal'
            $Response.StatusCode | Should -Be 200
            @($script:Calls.cmdlet) | Should -Be @('Get-Label', 'Get-AutoSensitivityLabelPolicy', 'Get-AutoSensitivityLabelRule')
            @($script:Calls.tenantid | Select-Object -Unique) | Should -Be @('contoso.onmicrosoft.com')
            $script:Calls[1].cmdParams.Identity | Should -Be $script:Policies.Portal.Guid
            $script:Calls[2].cmdParams.Policy | Should -Be $script:Policies.Portal.Guid
            $script:Saved.Count | Should -Be 1
            $script:Saved[0].PartitionKey | Should -Be 'AutoSensitivityLabelPolicyTemplate'
            [guid]::Parse($script:Saved[0].RowKey) | Should -Not -Be ([guid]::Empty)
            @($script:Logs | Where-Object Sev -EQ 'Info').Count | Should -Be 1
            $script:Logs[0].tenant | Should -Be 'contoso.onmicrosoft.com'
        }

        It 'captures the portal policy (All locations, eight AdvancedRule rules, a classifier) to the expected template' {
            $Response = Invoke-Capture 'Portal'
            ConvertTo-Canonical (Get-SavedTemplate) | Should -Be (ConvertTo-Canonical ($script:Expected | ConvertFrom-Json).Portal)
            $Response.Body.Results | Should -Be "Saved auto-labeling policy 'Contoso Regulated' as a template. Label: Confidential - Finance. Rules: 8. Locations: SharePoint, OneDrive. The source policy was in simulation. A template holds no mode: a deploy always creates the policy in simulation. This template uses the trainable classifier Healthcare; a tenant needs it to deploy the template."
        }

        It 'captures a cmdlet-made policy with flat rules to the expected template' {
            $null = Invoke-Capture 'Flat'
            ConvertTo-Canonical (Get-SavedTemplate) | Should -Be (ConvertTo-Canonical ($script:Expected | ConvertFrom-Json).Flat)
        }

        It 'captures an Exchange emails-only policy, which Microsoft returns as one rule, to the expected template' {
            $Response = Invoke-Capture 'Emails'
            ConvertTo-Canonical (Get-SavedTemplate) | Should -Be (ConvertTo-Canonical ($script:Expected | ConvertFrom-Json).Emails)
            $Response.Body.Results | Should -BeLike '*Locations: Exchange.*'
            $Response.Body.Results | Should -Not -BeLike '*trainable classifier*'
        }

        It 'takes each rule''s workload from LogicalWorkload, never from Workload, which lists every workload on every rule' {
            (Get-Rule 'Contoso Regulated Rule 1 identifiers-SPO').Workload | Should -BeLike '*Exchange, SharePoint*'
            $null = Invoke-Capture 'Portal'
            @((Get-SavedTemplate).Rules.Workload | Select-Object -Unique) | Should -Be @('SharePoint', 'OneDriveForBusiness')
        }

        It 'keeps the rules in Microsoft''s priority order, whatever order the read returns them in' {
            $script:RulesByGuid[$script:Policies.Portal.Guid] = @($script:Rules.Portal | Sort-Object -Property Name -Descending)
            $null = Invoke-Capture 'Portal'
            @((Get-SavedTemplate).Rules.Name)[0..2] | Should -Be @('Contoso Regulated Rule 1 identifiers-SPO', 'Contoso Regulated Rule 2 health-SPO', 'Contoso Regulated Rule 3 classifier-SPO')
        }

        It 'drops the id and rulePackId of an information type and keeps its name, in either key case' {
            Edit-AdvancedRule (Get-Rule 'Contoso Regulated Rule 4 SSN low-SPO') '{"Version":"1.0","Condition":{"Operator":"And","SubConditions":[{"ConditionName":"ContentContainsSensitiveInformation","Value":[{"Groups":[{"Name":"Default","Operator":"Or","Sensitivetypes":[{"Name":"Credit Card Number","Id":"50842eb7-edc8-4019-85dd-5a5c1f2bb085","rulePackId":"00000000-0000-0000-0000-000000000000","Mincount":1,"Maxcount":-1,"Confidencelevel":"High"},{"name":"U.S. Social Security Number (SSN)","id":"a44669fe-0d48-453d-a9b1-2cc83f2cba77","rulepackid":"00000000-0000-0000-0000-000000000000","mincount":2,"confidencelevel":"Low"}]}],"Operator":"And"}]}]}}'
            $null = Invoke-Capture 'Portal'
            $Types = (Get-SavedCondition 'Contoso Regulated Rule 4 SSN low-SPO').SubConditions[0].Value[0].Groups[0].Sensitivetypes
            @($Types.Name) | Should -Be @('Credit Card Number', 'U.S. Social Security Number (SSN)')
            foreach ($Type in $Types) { @($Type.PSObject.Properties.Name) | Should -Not -Contain 'Id' ; @($Type.PSObject.Properties.Name) | Should -Not -Contain 'id' }
            $script:Saved[0].JSON | Should -Not -Match '(?i)rulepackid'
            $script:Saved[0].JSON | Should -Not -Match '50842eb7|a44669fe'
        }

        It 'drops Minconfidence and Maxconfidence where Confidencelevel is set and keeps them where it is not' {
            Edit-AdvancedRule (Get-Rule 'Contoso Regulated Rule 4 SSN low-SPO') '{"Version":"1.0","Condition":{"Operator":"And","SubConditions":[{"ConditionName":"ContentContainsSensitiveInformation","Value":[{"Groups":[{"Name":"Default","Operator":"Or","Sensitivetypes":[{"Name":"Credit Card Number","Mincount":1,"Maxcount":-1,"Confidencelevel":"High","Minconfidence":85,"Maxconfidence":100},{"Name":"U.S. Social Security Number (SSN)","Mincount":1,"Maxcount":-1,"Minconfidence":60,"Maxconfidence":90}]}],"Operator":"And"}]}]}}'
            $null = Invoke-Capture 'Portal'
            $Types = (Get-SavedCondition 'Contoso Regulated Rule 4 SSN low-SPO').SubConditions[0].Value[0].Groups[0].Sensitivetypes
            @($Types[0].PSObject.Properties.Name) | Should -Be @('Name', 'Mincount', 'Maxcount', 'Confidencelevel')
            @($Types[1].PSObject.Properties.Name) | Should -Be @('Name', 'Mincount', 'Maxcount', 'Minconfidence', 'Maxconfidence')
        }

        It 'keeps a trainable classifier exactly as Microsoft stores it, and says which classifiers the template needs' {
            Edit-AdvancedRule (Get-Rule 'Contoso Regulated Rule 4 SSN low-SPO') '{"Version":"1.0","Condition":{"Operator":"And","SubConditions":[{"ConditionName":"ContentContainsSensitiveInformation","Value":[{"Groups":[{"Name":"Default","Operator":"Or","Sensitivetypes":[{"Name":"Healthcare","Id":"dcbada08-65bf-4561-b140-25d8fee4d143","Classifiertype":"MLModel"},{"Name":"Legal affairs","Id":"11111111-bbbb-4bbb-8bbb-000000000001","Classifiertype":"MLModel"}]}],"Operator":"And"}]}]}}'
            $Response = Invoke-Capture 'Portal'
            (Get-SavedCondition 'Contoso Regulated Rule 3 classifier-SPO').SubConditions[0].Value[0].Groups[0].Sensitivetypes[0].Id | Should -Be $script:HealthcareId
            (Get-SavedCondition 'Contoso Regulated Rule 4 SSN low-SPO').SubConditions[0].Value[0].Groups[0].Sensitivetypes[1].Id | Should -Be '11111111-bbbb-4bbb-8bbb-000000000001'
            $Response.Body.Results | Should -BeLike '*This template uses the trainable classifiers Healthcare, Legal affairs; a tenant needs them to deploy the template.'
        }

        It 'keeps every other condition as Microsoft returned it, including nested And, Or and Not conditions' {
            Edit-AdvancedRule (Get-Rule 'Contoso Regulated Rule 4 SSN low-SPO') '{"Version":"1.0","Condition":{"Operator":"And","SubConditions":[{"Operator":"Not","SubConditions":[{"ConditionName":"ContentExtensionMatchesWords","Value":["tmp"],"GlobalListIds":null}]},{"Operator":"Or","SubConditions":[{"ConditionName":"ContentContainsSensitiveInformation","Value":[{"id":"a44669fe-0d48-453d-a9b1-2cc83f2cba77","name":"U.S. Social Security Number (SSN)","mincount":"1","confidencelevel":"Low","minconfidence":"55"}]},{"ConditionName":"DocumentNameMatchesWords","Value":["payroll"]}]}]}}'
            $null = Invoke-Capture 'Portal'
            $Condition = Get-SavedCondition 'Contoso Regulated Rule 4 SSN low-SPO'
            $Condition.SubConditions[0].Operator | Should -Be 'Not'
            $Condition.SubConditions[0].SubConditions[0].Value | Should -Be 'tmp'
            $Condition.SubConditions[1].SubConditions[1].Value | Should -Be 'payroll'
            @($Condition.SubConditions[1].SubConditions[0].Value[0].PSObject.Properties.Name) | Should -Be @('name', 'mincount', 'confidencelevel')
        }

        It 'states Disabled as a boolean on every rule, true only for a rule turned off' {
            (Get-Rule 'Contoso Regulated Rule 2 health-ODB').Disabled = $true
            $null = Invoke-Capture 'Portal'
            $Rules = (Get-SavedTemplate).Rules
            @($Rules | Where-Object { $null -eq $_.PSObject.Properties['Disabled'] }).Count | Should -Be 0
            foreach ($Rule in $Rules) { $Rule.Disabled | Should -BeOfType [bool] }
            @($Rules | Where-Object Disabled).Name | Should -Be @('Contoso Regulated Rule 2 health-ODB')
        }

        It 'names the other conditions of the rules once each, and says to check them in other tenants' {
            Edit-AdvancedRule (Get-Rule 'Contoso Regulated Rule 4 SSN low-SPO') '{"Version":"1.0","Condition":{"Operator":"And","SubConditions":[{"ConditionName":"SenderDomainIs","Value":["clienta.example"]},{"Operator":"Not","SubConditions":[{"ConditionName":"FromMemberOf","Value":["finance@clienta.example"]},{"ConditionName":"SenderDomainIs","Value":["other.example"]}]},{"ConditionName":"ContentContainsSensitiveInformation","Value":[{"Groups":[{"Name":"Default","Operator":"Or","Sensitivetypes":[{"Name":"Credit Card Number","Mincount":1,"Maxcount":-1,"Confidencelevel":"High"}]}],"Operator":"And"}]}]}}'
            $Response = Invoke-Capture 'Portal'
            $Response.StatusCode | Should -Be 200
            $Response.Body.Results | Should -Match ([regex]::Escape("The rules also use these conditions: FromMemberOf, SenderDomainIs. Their values can name one tenant's senders, groups, domains or people, so check they make sense in other tenants before deploying the template."))
        }

        It 'names no other condition when the rules hold only information types and classifiers' {
            (Invoke-Capture 'Portal').Body.Results | Should -Not -BeLike '*other conditions*'
        }

        It 'keeps no mode and says which mode the policy was in: <Mode>' -ForEach @(
            @{ Mode = 'TestWithoutNotifications'; Words = 'in simulation' }
            @{ Mode = 'Enable'; Words = 'on' }
            @{ Mode = 'Disable'; Words = 'off' }
        ) {
            $script:Policies.Portal.Mode = $Mode
            $Response = Invoke-Capture 'Portal'
            (Get-SavedTemplate).PSObject.Properties['Mode'] | Should -BeNullOrEmpty
            $script:Saved[0].JSON | Should -Not -Match 'TestWithoutNotifications|"Enable"'
            $Response.Body.Results | Should -BeLike "*The source policy was $Words. A template holds no mode: a deploy always creates the policy in simulation.*"
        }

        It 'stores the overwrite pair as Microsoft stores it, with the workloads in Microsoft''s order and spacing' {
            $script:Policies.Portal.ApplySensitivityLabelOverwriteWorkloads = 'OneDriveForBusiness,Exchange,  SharePoint'
            $null = Invoke-Capture 'Portal'
            (Get-SavedTemplate).OverwriteLabel | Should -BeFalse
            (Get-SavedTemplate).ApplySensitivityLabelOverwriteWorkloads | Should -Be 'Exchange, SharePoint, OneDriveForBusiness'
        }

        It 'leaves the overwrite setting out when the policy holds Microsoft''s default (OverwriteLabel false, workloads None)' {
            $null = Invoke-Capture 'Flat'
            (Get-SavedTemplate).PSObject.Properties['OverwriteLabel'] | Should -BeNullOrEmpty
            (Get-SavedTemplate).PSObject.Properties['ApplySensitivityLabelOverwriteWorkloads'] | Should -BeNullOrEmpty
        }

        It 'refuses a policy whose overwrite pair is not one the portal makes, with Microsoft''s rule in plain words' {
            $script:Policies.Portal.ApplySensitivityLabelOverwriteWorkloads = 'SharePoint, OneDriveForBusiness'
            $Response = Invoke-Capture 'Portal'
            $Response.StatusCode | Should -Be 400
            $Response.Body.Results | Should -BeLike 'Microsoft takes only two overwrite settings*"Emails only" is OverwriteLabel true*'
            $script:Saved.Count | Should -Be 0
        }

        It 'keeps All for a workload and leaves out a workload with named sites, keeping its rules, and says the template cannot create the policy' {
            $script:Policies.Portal.SharePointLocation = @('https://contoso.sharepoint.com/sites/finance', 'https://contoso.sharepoint.com/sites/hr', 'https://contoso.sharepoint.com/sites/legal')
            $Response = Invoke-Capture 'Portal'
            $Response.StatusCode | Should -Be 200
            $Template = Get-SavedTemplate
            $Template.PSObject.Properties['SharePointLocation'] | Should -BeNullOrEmpty
            @($Template.OneDriveLocation) | Should -Be @('All')
            @($Template.Rules | Where-Object Workload -EQ 'SharePoint').Count | Should -Be 4
            $script:Saved[0].JSON | Should -Not -Match 'sharepoint.com'
            $Response.Body.Results | Should -Not -BeLike '*holds no location*'
            $Response.Body.Results | Should -Match ([regex]::Escape("Left out the policy's locations (SharePoint (3 sites)). This template can only update an existing policy named 'Contoso Regulated' and cannot create one. To let it create the policy for all of a location, add it to the template, for example `"SharePointLocation`": [`"All`"]."))
        }

        It 'leaves out the location of a workload narrowed by <Case>, with no hint to widen it' -ForEach @(
            @{ Case = 'an exclusion'; Field = 'SharePointLocationException'; Value = @('https://contoso.sharepoint.com/sites/hr'); Words = 'SharePoint (all, 1 excluded)' }
            @{ Case = 'an adaptive scope'; Field = 'OneDriveAdaptiveScopes'; Value = @('Finance accounts'); Words = 'OneDrive (all, adaptive scopes)' }
            @{ Case = 'an OneDrive shared-by exclusion'; Field = 'ExceptIfOneDriveSharedBy'; Value = @('someone@contoso.com'); Words = 'OneDrive (all, shared-by filters)' }
            @{ Case = 'an OneDrive shared-by filter'; Field = 'OneDriveSharedBy'; Value = @('someone@contoso.com'); Words = 'OneDrive (all, shared-by filters)' }
            @{ Case = 'an OneDrive shared-by group filter'; Field = 'OneDriveSharedByMemberOf'; Value = @('Finance team'); Words = 'OneDrive (all, shared-by filters)' }
            @{ Case = 'an OneDrive shared-by group exclusion'; Field = 'ExceptIfOneDriveSharedByMemberOf'; Value = @('Finance team'); Words = 'OneDrive (all, shared-by filters)' }
            @{ Case = 'an administrative unit scope'; Field = 'PolicyRBACScopes'; Value = @('11111111-aaaa-4aaa-8aaa-0000000000f1'); Words = 'administrative units' }
            @{ Case = 'an administrative unit constraint'; Field = 'PolicyConstraints'; Value = '{"AdministrativeUnit":["11111111-aaaa-4aaa-8aaa-0000000000f1"]}'; Words = 'administrative units' }
            @{ Case = 'an unreadable constraint'; Field = 'PolicyConstraints'; Value = 'not json'; Words = 'administrative units' }
        ) {
            $script:Policies.Portal | Add-Member -NotePropertyName $Field -NotePropertyValue $Value -Force
            $Response = Invoke-Capture 'Portal'
            $Response.StatusCode | Should -Be 200
            $Response.Body.Results | Should -Match ([regex]::Escape("Left out the policy's locations ($Words). This template can only update an existing policy named 'Contoso Regulated' and cannot create one."))
            $Response.Body.Results | Should -Not -BeLike '*To let it create*'
            if ($Field -in 'PolicyRBACScopes', 'PolicyConstraints') {
                (Get-SavedTemplate).PSObject.Properties.Name | Should -Not -Contain 'SharePointLocation'
                (Get-SavedTemplate).PSObject.Properties.Name | Should -Not -Contain 'OneDriveLocation'
            }
        }

        It 'keeps the emails-only overwrite setting without widening an administrative unit to all of Exchange' {
            $script:Policies.Emails.PolicyRBACScopes = @('11111111-aaaa-4aaa-8aaa-0000000000f1')
            $Response = Invoke-Capture 'Emails'
            $Response.StatusCode | Should -Be 200
            $Response.Body.Results | Should -BeLike '*Locations: none kept.*administrative units*'
            $Template = Get-SavedTemplate
            $Template.PSObject.Properties.Name | Should -Not -Contain 'ExchangeLocation'
            $Template.OverwriteLabel | Should -BeTrue
            $Template.ApplySensitivityLabelOverwriteWorkloads | Should -Be 'Exchange'
        }

        It 'leaves out an Exchange location narrowed by a sender filter' {
            $script:Policies.Emails | Add-Member -NotePropertyName 'ExchangeSenderMemberOf' -NotePropertyValue @('Finance team') -Force
            $Response = Invoke-Capture 'Emails'
            (Get-SavedTemplate).PSObject.Properties['ExchangeLocation'] | Should -BeNullOrEmpty
            @((Get-SavedTemplate).Rules).Count | Should -Be 1
            $Response.Body.Results | Should -Match ([regex]::Escape("Left out the policy's locations (Exchange (all, sender filters))."))
        }

        It 'saves a policy with no rules and no kept location' {
            $script:RulesByGuid[$script:Policies.Flat.Guid] = $null
            $script:Policies.Flat.SharePointLocation = @('https://contoso.sharepoint.com/sites/finance')
            $script:Policies.Flat.OneDriveLocation = @()
            $Response = Invoke-Capture 'Flat'
            $Response.StatusCode | Should -Be 200
            @((Get-SavedTemplate).Rules).Count | Should -Be 0
            $Response.Body.Results | Should -BeLike '*Rules: 0. Locations: none kept.*'
        }

        It 'saves a Microsoft label, whose Name is a Guid, by its display name' {
            $script:Policies.Portal.ApplySensitivityLabel = 'defa4170-0d19-0005-0001-bc88714345d2'
            $Response = Invoke-Capture 'Portal'
            $Response.StatusCode | Should -Be 200
            (Get-SavedTemplate).ApplySensitivityLabel.DisplayName | Should -Be 'Public'
            $script:Saved[0].JSON | Should -Not -Match 'defa4170-'
            $Response.Body.Results | Should -BeLike '*Label: Public.*'
        }

        It 'saves a sublabel with its parent''s display name' {
            $script:Policies.Portal.ApplySensitivityLabel = 'defa4170-0d19-0005-0007-bc88714345d2'
            $Response = Invoke-Capture 'Portal'
            (Get-SavedTemplate).ApplySensitivityLabel.DisplayName | Should -Be 'All Employees'
            (Get-SavedTemplate).ApplySensitivityLabel.ParentDisplayName | Should -Be 'Confidential'
            $Response.Body.Results | Should -BeLike '*Label: Confidential / All Employees.*'
        }

        It 'refuses the capture when the policy applies <Case>' -ForEach @(
            @{ Case = 'a label that is not in the tenant'; Label = 'Retired label'; Words = "applies label 'Retired label', which is not a label in contoso.onmicrosoft.com" }
            @{ Case = 'a label group'; Label = 'defa4170-0d19-0005-0005-bc88714345d2'; Words = "applies 'Confidential', which is a label group" }
            @{ Case = 'no label'; Label = ''; Words = 'applies no sensitivity label' }
        ) {
            $script:Policies.Portal.ApplySensitivityLabel = $Label
            $script:Policies.Portal.LabelDisplayName = $Label
            $Response = Invoke-Capture 'Portal'
            $Response.StatusCode | Should -Be 400
            $Response.Body.Results | Should -BeLike "Auto-labeling policy 'Contoso Regulated' $Words*so it was not saved as a template."
            $script:Saved.Count | Should -Be 0
            @($script:Logs.Sev) | Should -Be @('Warning')
        }

        It 'refuses the capture when the label is being deleted' {
            (Get-Label 'Confidential - Finance').Mode = 'PendingDeletion'
            $Response = Invoke-Capture 'Portal'
            $Response.StatusCode | Should -Be 400
            $Response.Body.Results | Should -BeLike "*applies label 'Confidential - Finance', which is being deleted*"
            $script:Saved.Count | Should -Be 0
        }

        It 'refuses the capture when the label''s parent is not in the tenant' {
            $script:Policies.Portal.ApplySensitivityLabel = 'defa4170-0d19-0005-0007-bc88714345d2'
            (Get-Label 'Confidential').Guid = '11111111-aaaa-4aaa-8aaa-0000000000f2'
            $Response = Invoke-Capture 'Portal'
            $Response.StatusCode | Should -Be 400
            $Response.Body.Results | Should -BeLike "*applies label 'All Employees', whose parent label is not in contoso.onmicrosoft.com*"
        }

        It 'refuses a policy that is being deleted' {
            $script:Policies.Portal.Mode = 'PendingDeletion'
            $Response = Invoke-Capture 'Portal'
            $Response.StatusCode | Should -Be 400
            $Response.Body.Results | Should -Be "Auto-labeling policy 'Contoso Regulated' is being deleted, so it was not saved as a template."
            $script:Saved.Count | Should -Be 0
        }

        It 'answers 404, from Microsoft''s own not-found answer, when the policy is gone' {
            $Response = Invoke-Add @{ tenantFilter = 'contoso.onmicrosoft.com'; Guid = 'aaaaaaaa-0000-0000-0000-000000000009' }
            $Response.StatusCode | Should -Be 404
            $Response.Body.Results | Should -Be 'This auto-labeling policy no longer exists in contoso.onmicrosoft.com. Refresh the list and try again.'
            @($script:Calls.cmdlet) | Should -Be @('Get-Label', 'Get-AutoSensitivityLabelPolicy')
            $script:Saved.Count | Should -Be 0
            @($script:Logs.Sev) | Should -Be @('Warning')
        }

        It 'answers 500, saves nothing and logs an error when the read of <Cmdlet> <Mode>' -ForEach @(
            @{ Cmdlet = 'Get-Label'; Mode = 'Throw' }
            @{ Cmdlet = 'Get-Label'; Mode = 'WriteError' }
            @{ Cmdlet = 'Get-AutoSensitivityLabelPolicy'; Mode = 'Throw' }
            @{ Cmdlet = 'Get-AutoSensitivityLabelPolicy'; Mode = 'WriteError' }
            @{ Cmdlet = 'Get-AutoSensitivityLabelRule'; Mode = 'Throw' }
            @{ Cmdlet = 'Get-AutoSensitivityLabelRule'; Mode = 'WriteError' }
        ) {
            $script:FailOn = $Cmdlet
            $script:FailMode = $Mode
            $Response = Invoke-Capture 'Portal'
            $Response.StatusCode | Should -Be 500
            $Response.Body.Results | Should -BeLike 'Failed to save the auto-labeling policy template:*'
            $script:Saved.Count | Should -Be 0
            @($script:Logs.Sev) | Should -Be @('Error')
        }

        It 'answers 400 without any call when <Case>' -ForEach @(
            @{ Case = 'no tenant is named'; Body = @{ Guid = '348c28ba-81d6-4781-b583-b1b6b4f65277' } }
            @{ Case = 'all tenants are named'; Body = @{ tenantFilter = 'AllTenants'; Guid = '348c28ba-81d6-4781-b583-b1b6b4f65277' } }
            @{ Case = 'no policy GUID is given'; Body = @{ tenantFilter = 'contoso.onmicrosoft.com' } }
            @{ Case = 'the policy GUID is a name'; Body = @{ tenantFilter = 'contoso.onmicrosoft.com'; Guid = 'Contoso Regulated' } }
            @{ Case = 'the policy GUID is empty'; Body = @{ tenantFilter = 'contoso.onmicrosoft.com'; Guid = '00000000-0000-0000-0000-000000000000' } }
        ) {
            (Invoke-Add $Body).StatusCode | Should -Be 400
            $script:Calls.Count | Should -Be 0
            $script:Saved.Count | Should -Be 0
            @($script:Logs.Sev) | Should -Be @('Warning')
        }

        It 'answers 500 without saving when the duplicate check reports a table read error' {
            $ErrorActionPreference = 'Continue'
            $script:TableReadFails = $true
            $Response = Invoke-Capture 'Portal'
            $Response.StatusCode | Should -Be 500
            $script:Saved.Count | Should -Be 0
            @($script:Logs.Sev) | Should -Be @('Error')
        }

        It 'warns, without refusing, when another template already describes the policy' {
            $script:StoredRows = @(
                [pscustomobject]@{ PartitionKey = 'AutoSensitivityLabelPolicyTemplate'; RowKey = '1'; JSON = '{"Name":"Other policy"}' }
                [pscustomobject]@{ PartitionKey = 'AutoSensitivityLabelPolicyTemplate'; RowKey = '2'; JSON = '{"Name":"Contoso Regulated"}' }
            )
            $Response = Invoke-Capture 'Portal'
            $Response.StatusCode | Should -Be 200
            $script:Saved.Count | Should -Be 1
            $Response.Body.Results | Should -BeLike "*Another saved template already describes auto-labeling policy 'Contoso Regulated'.*"
        }

        It 'answers 403 without any call when the role cannot create shared templates' {
            $script:WriteAccess = $false
            (Invoke-Capture 'Portal').StatusCode | Should -Be 403
            $script:Calls.Count | Should -Be 0
            $script:Saved.Count | Should -Be 0
        }

        It 'is not an AnyTenant endpoint, so the dispatcher checks the captured tenant against the caller''s tenants' {
            $Functionality = ([System.Management.Automation.Language.Parser]::ParseFile($script:EndpointFile, [ref]$null, [ref]$null)).FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true)[0].GetHelpContent().Functionality
            $Functionality.Trim() | Should -Be 'Entrypoint'
        }
    }

    Context 'hand-written template' {
        BeforeAll {
            $script:Group = '{"Groups":[{"Name":"Default","Operator":"Or","Sensitivetypes":[{"Name":"Credit Card Number","Mincount":1,"Maxcount":-1,"Confidencelevel":"High"}]}],"Operator":"And"}'
            $script:Rule = '{"Name":"Cards-SPO","Workload":"SharePoint","AdvancedRule":{"Version":"1.0","Condition":{"Operator":"And","SubConditions":[{"ConditionName":"ContentContainsSensitiveInformation","Value":[' + $script:Group + ']}]}}}'
            function Get-TemplateJson([string]$Extra = '', [string]$Rules = $script:Rule, [string]$Head = '"Name":"Contoso cards","ApplySensitivityLabel":{"DisplayName":"Restricted"},"SharePointLocation":["All"]', [switch]$NoRules) {
                '{' + $Head + $(if ($Rules) { ',"Rules":[' + $Rules + ']' } elseif (-not $NoRules -and $Head -notmatch '"Rules"') { ',"Rules":[]' }) + $(if ($Extra) { ',' + $Extra }) + '}'
            }
            function Add-Json([string]$Json) { Invoke-Add @{ PowerShellCommand = $Json } }
        }

        It 'counts no rules when the template has an empty list of Rules' {
            $Response = Add-Json (Get-TemplateJson -Rules '' -Head '"Name":"P","ApplySensitivityLabel":{"DisplayName":"R"},"Rules":[]')
            $Response.StatusCode | Should -Be 200
            $Response.Body.Results | Should -BeLike '*Rules: 0.*'
        }

        It 'stores the template without reading any tenant, as written, and logs it globally' {
            $Json = Get-TemplateJson '"Comment":"Cards","OneDriveLocation":["All"],"OverwriteLabel":false,"ApplySensitivityLabelOverwriteWorkloads":"Exchange, SharePoint, OneDriveForBusiness"'
            $Response = Add-Json $Json
            $Response.StatusCode | Should -Be 200
            $script:Calls.Count | Should -Be 0
            $Saved = Get-SavedTemplate
            $Saved.Name | Should -Be 'Contoso cards'
            $Saved.ApplySensitivityLabel.DisplayName | Should -Be 'Restricted'
            $Saved.Rules[0].AdvancedRule.Condition.SubConditions[0].Value[0].Groups[0].Sensitivetypes[0].Name | Should -Be 'Credit Card Number'
            $script:Logs[0].tenant | Should -Be 'Global'
            $Response.Body.Results | Should -Be "Saved auto-labeling policy 'Contoso cards' as a template. Label: Restricted. Rules: 1. Locations: SharePoint, OneDrive."
        }

        It 'keeps an information type''s id as written, and names a classifier the template uses' {
            $Classifier = '{"Name":"Health-SPO","Workload":"SharePoint","AdvancedRule":{"Version":"1.0","Condition":{"Operator":"And","SubConditions":[{"ConditionName":"ContentContainsSensitiveInformation","Value":[{"Groups":[{"Name":"Default","Operator":"Or","Sensitivetypes":[{"Name":"Healthcare","Id":"dcbada08-65bf-4561-b140-25d8fee4d143","Classifiertype":"MLModel"},{"Name":"Credit Card Number","Id":"50842eb7-edc8-4019-85dd-5a5c1f2bb085","Minconfidence":85,"Confidencelevel":"High"}]}],"Operator":"And"}]}]}}}'
            $Response = Add-Json (Get-TemplateJson -Rules $Classifier)
            $Response.StatusCode | Should -Be 200
            $script:Saved[0].JSON | Should -Match '50842eb7'
            $Response.Body.Results | Should -BeLike '*This template uses the trainable classifier Healthcare; a tenant needs it to deploy the template.'
        }

        It 'accepts the two overwrite settings the portal makes, whatever the order, case and spacing of the workloads' -ForEach @(
            @{ Head = '"Name":"P","ApplySensitivityLabel":{"DisplayName":"R"},"SharePointLocation":["All"],"OverwriteLabel":false,"ApplySensitivityLabelOverwriteWorkloads":["onedriveforbusiness","Exchange"," SharePoint"]'; Workloads = 'Exchange, SharePoint, OneDriveForBusiness'; Overwrite = $false }
            @{ Head = '"Name":"P","ApplySensitivityLabel":{"DisplayName":"R"},"ExchangeLocation":["All"],"OverwriteLabel":"true","ApplySensitivityLabelOverwriteWorkloads":"Exchange"'; Workloads = 'Exchange'; Overwrite = $true }
        ) {
            $Response = Add-Json (Get-TemplateJson -Rules '' -Head $Head)
            $Response.StatusCode | Should -Be 200
            (Get-SavedTemplate).ApplySensitivityLabelOverwriteWorkloads | Should -Be $Workloads
            (Get-SavedTemplate).OverwriteLabel | Should -BeOfType [bool]
            (Get-SavedTemplate).OverwriteLabel | Should -Be $Overwrite
            $script:Saved[0].JSON | Should -Not -Match '"OverwriteLabel": "'
        }

        It 'saves the pair complete as booleans: OverwriteLabel <Given> with the all-locations workloads' -ForEach @(
            @{ Given = 'absent'; Part = ''; Expected = $false }
            @{ Given = 'the text "false"'; Part = '"OverwriteLabel":"false",'; Expected = $false }
        ) {
            $Head = '"Name":"P","ApplySensitivityLabel":{"DisplayName":"R"},"SharePointLocation":["All"],' + $Part + '"ApplySensitivityLabelOverwriteWorkloads":"Exchange, SharePoint, OneDriveForBusiness"'
            (Add-Json (Get-TemplateJson -Rules '' -Head $Head)).StatusCode | Should -Be 200
            (Get-SavedTemplate).OverwriteLabel | Should -BeOfType [bool]
            (Get-SavedTemplate).OverwriteLabel | Should -Be $Expected
        }

        It 'leaves both overwrite fields out for Microsoft''s default pair: <Case>' -ForEach @(
            @{ Case = 'OverwriteLabel false alone'; Extra = '"OverwriteLabel":false' }
            @{ Case = 'the text "false" with workloads None'; Extra = '"OverwriteLabel":"false","ApplySensitivityLabelOverwriteWorkloads":"None"' }
            @{ Case = 'false with empty workloads'; Extra = '"OverwriteLabel":false,"ApplySensitivityLabelOverwriteWorkloads":""' }
        ) {
            $Head = '"Name":"P","ApplySensitivityLabel":{"DisplayName":"R"},' + $Extra
            (Add-Json (Get-TemplateJson -Rules '' -Head $Head)).StatusCode | Should -Be 200
            (Get-SavedTemplate).PSObject.Properties['OverwriteLabel'] | Should -BeNullOrEmpty
            (Get-SavedTemplate).PSObject.Properties['ApplySensitivityLabelOverwriteWorkloads'] | Should -BeNullOrEmpty
        }

        It 'accepts both overwrite fields absent, or None, and a template with no rules' {
            (Add-Json (Get-TemplateJson -Rules '' -Head '"Name":"P","ApplySensitivityLabel":{"DisplayName":"R"},"Rules":[]')).StatusCode | Should -Be 200
            $script:Saved.Clear()
            (Add-Json (Get-TemplateJson -Rules '' -Head '"Name":"P","ApplySensitivityLabel":{"DisplayName":"R"},"ApplySensitivityLabelOverwriteWorkloads":"None","Rules":[]')).StatusCode | Should -Be 200
            (Get-SavedTemplate).PSObject.Properties['ApplySensitivityLabelOverwriteWorkloads'] | Should -BeNullOrEmpty
        }

        It 'refuses what the deploy would refuse, with the deploy''s own words, and stores nothing: <Case>' -ForEach @(
            @{ Case = 'Rules is missing'; Head = '"Name":"P","ApplySensitivityLabel":{"DisplayName":"R"}'; Rules = $false; Words = 'the template needs Rules' }
            @{ Case = 'Rules is null'; Head = '"Name":"P","ApplySensitivityLabel":{"DisplayName":"R"},"Rules":null'; Rules = $false; Words = 'the template needs Rules' }
            @{ Case = 'the template holds a field the deploy does not know'; Head = '"Name":"P","ApplySensitivityLabel":{"DisplayName":"R"},"Priority":0'; Rules = $true; Words = "the template holds 'Priority'" }
            @{ Case = 'a location field is mistyped'; Head = '"Name":"P","ApplySensitivityLabel":{"DisplayName":"R"},"SharePointLocations":["All"]'; Rules = $true; Words = "the template holds 'SharePointLocations'" }
            @{ Case = 'a rule holds a field the deploy does not know'; Head = '"Name":"P","ApplySensitivityLabel":{"DisplayName":"R"}'; Rules = $true; Extra = '"Comment":"x"'; Words = "holds 'Comment'" }
            @{ Case = 'Disabled is text'; Head = '"Name":"P","ApplySensitivityLabel":{"DisplayName":"R"}'; Rules = $true; Extra = '"Disabled":"true"'; Words = 'must be true or false' }
            @{ Case = 'Disabled is null'; Head = '"Name":"P","ApplySensitivityLabel":{"DisplayName":"R"}'; Rules = $true; Extra = '"Disabled":null'; Words = 'must be true or false' }
        ) {
            $Rule = if ($Rules) { $script:Rule.Substring(0, $script:Rule.Length - 1) + $(if ($Extra) { ',' + $Extra }) + '}' }
            $Response = Add-Json (Get-TemplateJson -Head $Head -Rules $Rule -NoRules:(-not $Rules))
            $Response.StatusCode | Should -Be 400
            $Response.Body.Results | Should -Match ([regex]::Escape($Words))
            $script:Saved.Count | Should -Be 0
            @($script:Logs.Sev) | Should -Be @('Warning')
        }

        It 'still saves every shape the deploy can take: <Case>' -ForEach @(
            @{ Case = 'no locations at all, so it can only update'; Head = '"Name":"P","ApplySensitivityLabel":{"DisplayName":"R"}' }
            @{ Case = 'a label held as a variable'; Head = '"Name":"P","ApplySensitivityLabel":{"DisplayName":"%RestrictedLabel%"},"SharePointLocation":["All"]' }
            @{ Case = 'a sublabel with its parent held as a variable'; Head = '"Name":"P","ApplySensitivityLabel":{"DisplayName":"Finance","ParentDisplayName":"%ParentLabel%"},"SharePointLocation":["All"]' }
            @{ Case = 'the overwrite pair written with a text boolean, which is stored as a boolean'; Head = '"Name":"P","ApplySensitivityLabel":{"DisplayName":"R"},"SharePointLocation":["All"],"OverwriteLabel":"false","ApplySensitivityLabelOverwriteWorkloads":"Exchange, SharePoint, OneDriveForBusiness"' }
            @{ Case = 'OverwriteLabel false and nothing else'; Head = '"Name":"P","ApplySensitivityLabel":{"DisplayName":"R"},"SharePointLocation":["All"],"OverwriteLabel":false' }
            @{ Case = 'a template GUID, which a list row carries'; Head = '"Name":"P","ApplySensitivityLabel":{"DisplayName":"R"},"SharePointLocation":["All"],"GUID":"7c1e9d55-6f0c-4f7a-9a59-0d7bfe2c7a11"' }
        ) {
            $Response = Add-Json (Get-TemplateJson -Head $Head)
            $Response.StatusCode | Should -Be 200
            $script:Saved.Count | Should -Be 1
        }

        It 'saves a capture of each fixture policy, through the same check the deploy runs: <Name>' -ForEach @(
            @{ Name = 'Portal' }
            @{ Name = 'Flat' }
            @{ Name = 'Emails' }
        ) {
            $Response = Invoke-Capture $Name
            $Response.StatusCode | Should -Be 200
            $script:Saved.Count | Should -Be 1
            { Compare-CIPPAutoSensitivityLabelPolicy -Template (Get-SavedTemplate) -Labels @() -Policies @() -Rules @() } | Should -Not -Throw
        }

        It 'answers 400 and stores nothing when <Case>' -ForEach @(
            @{ Case = 'it is not JSON'; Json = '{"Name":'; Words = 'not valid JSON' }
            @{ Case = 'it is a list'; Json = '[{"Name":"P"}]'; Words = 'one JSON object' }
            @{ Case = 'it has no Name'; Json = '{"ApplySensitivityLabel":{"DisplayName":"R"}}'; Words = 'needs the Name' }
            @{ Case = 'it has no label'; Json = '{"Name":"P"}'; Words = 'needs the label to apply' }
            @{ Case = 'the label is plain text'; Json = '{"Name":"P","ApplySensitivityLabel":"Restricted"}'; Words = 'needs the label to apply' }
            @{ Case = 'the label has no DisplayName'; Json = '{"Name":"P","ApplySensitivityLabel":{"ParentDisplayName":"Confidential"}}'; Words = 'needs the label to apply' }
            @{ Case = 'it holds a Mode'; Json = '{"Name":"P","ApplySensitivityLabel":{"DisplayName":"R"},"Mode":"Enable"}'; Words = 'holds no mode' }
            @{ Case = 'a location is a named site'; Json = '{"Name":"P","ApplySensitivityLabel":{"DisplayName":"R"},"SharePointLocation":["https://contoso.sharepoint.com/sites/hr"]}'; Words = 'SharePointLocation can only be ["All"]' }
            @{ Case = 'a location is the text All'; Json = '{"Name":"P","ApplySensitivityLabel":{"DisplayName":"R"},"OneDriveLocation":"All"}'; Words = 'OneDriveLocation can only be ["All"]' }
            @{ Case = 'a location is empty'; Json = '{"Name":"P","ApplySensitivityLabel":{"DisplayName":"R"},"ExchangeLocation":[]}'; Words = 'ExchangeLocation can only be ["All"]' }
            @{ Case = 'a location lists All and a site'; Json = '{"Name":"P","ApplySensitivityLabel":{"DisplayName":"R"},"SharePointLocation":["All","https://contoso.sharepoint.com"]}'; Words = 'SharePointLocation can only be ["All"]' }
            @{ Case = 'OverwriteLabel is not true or false'; Json = '{"Name":"P","ApplySensitivityLabel":{"DisplayName":"R"},"OverwriteLabel":"maybe"}'; Words = 'OverwriteLabel must be true or false' }
            @{ Case = 'overwrite is true without the Exchange workload'; Json = '{"Name":"P","ApplySensitivityLabel":{"DisplayName":"R"},"ExchangeLocation":["All"],"OverwriteLabel":true}'; Words = 'only two overwrite settings' }
            @{ Case = 'overwrite is false with only the Exchange workload'; Json = '{"Name":"P","ApplySensitivityLabel":{"DisplayName":"R"},"ExchangeLocation":["All"],"OverwriteLabel":false,"ApplySensitivityLabelOverwriteWorkloads":"Exchange"}'; Words = 'only two overwrite settings' }
            @{ Case = 'the workloads are SharePoint and OneDrive without Exchange'; Json = '{"Name":"P","ApplySensitivityLabel":{"DisplayName":"R"},"SharePointLocation":["All"],"ApplySensitivityLabelOverwriteWorkloads":"SharePoint, OneDriveForBusiness"}'; Words = 'only two overwrite settings' }
            @{ Case = 'the workloads include one Microsoft''s portal does not set'; Json = '{"Name":"P","ApplySensitivityLabel":{"DisplayName":"R"},"SharePointLocation":["All"],"ApplySensitivityLabelOverwriteWorkloads":"Exchange, SharePoint, OneDriveForBusiness, Applications"}'; Words = 'only two overwrite settings' }
            @{ Case = 'emails-only overwrite has no Exchange location'; Json = '{"Name":"P","ApplySensitivityLabel":{"DisplayName":"R"},"SharePointLocation":["All"],"OverwriteLabel":true,"ApplySensitivityLabelOverwriteWorkloads":"Exchange"}'; Words = 'needs an ExchangeLocation' }
        ) {
            $Response = Add-Json $Json
            $Response.StatusCode | Should -Be 400
            $Response.Body.Results | Should -Match ([regex]::Escape($Words))
            $script:Saved.Count | Should -Be 0
            $script:Calls.Count | Should -Be 0
            @($script:Logs.Sev) | Should -Be @('Warning')
        }

        It 'answers 400 and stores nothing when a rule <Case>' -ForEach @(
            @{ Case = 'has no name'; Rule = '{"Workload":"SharePoint","AdvancedRule":{"Condition":{}}}'; Words = 'Every rule needs a Name' }
            @{ Case = 'has a blank name'; Rule = '{"Name":" ","Workload":"SharePoint","AdvancedRule":{"Condition":{}}}'; Words = 'Every rule needs a Name' }
            @{ Case = 'has no workload'; Rule = '{"Name":"R","AdvancedRule":{"Condition":{}}}'; Words = "Rule 'R' has the Workload ''" }
            @{ Case = 'has the workload Teams'; Rule = '{"Name":"R","Workload":"Teams","AdvancedRule":{"Condition":{}}}'; Words = "Rule 'R' has the Workload 'Teams'. It must be Exchange, SharePoint or OneDriveForBusiness" }
            @{ Case = 'has the workload OneDrive instead of OneDriveForBusiness'; Rule = '{"Name":"R","Workload":"OneDrive","AdvancedRule":{"Condition":{}}}'; Words = "has the Workload 'OneDrive'" }
            @{ Case = 'has no AdvancedRule'; Rule = '{"Name":"R","Workload":"SharePoint"}'; Words = "Rule 'R' needs an AdvancedRule that is a JSON object with a Condition, not text" }
            @{ Case = 'has an AdvancedRule that is text'; Rule = '{"Name":"R","Workload":"SharePoint","AdvancedRule":"{\"Version\":\"1.0\",\"Condition\":{}}"}'; Words = 'needs an AdvancedRule that is a JSON object' }
            @{ Case = 'has an AdvancedRule without a Condition'; Rule = '{"Name":"R","Workload":"SharePoint","AdvancedRule":{"Version":"1.0"}}'; Words = 'needs an AdvancedRule that is a JSON object' }
            @{ Case = 'has an information type without a Name'; Rule = '{"Name":"R","Workload":"SharePoint","AdvancedRule":{"Condition":{"Operator":"And","SubConditions":[{"ConditionName":"ContentContainsSensitiveInformation","Value":[{"Groups":[{"Operator":"Or","Sensitivetypes":[{"Id":"50842eb7-edc8-4019-85dd-5a5c1f2bb085","Confidencelevel":"High"}]}]}]}]}}}'; Words = "Rule 'R' has an information type without a Name" }
            @{ Case = 'has a flat information type without a Name'; Rule = '{"Name":"R","Workload":"SharePoint","AdvancedRule":{"Condition":{"Operator":"And","SubConditions":[{"ConditionName":"ContentContainsSensitiveInformation","Value":[{"id":"50842eb7-edc8-4019-85dd-5a5c1f2bb085"}]}]}}}'; Words = "Rule 'R' has an information type without a Name" }
            @{ Case = 'has a classifier without an Id'; Rule = '{"Name":"R","Workload":"SharePoint","AdvancedRule":{"Condition":{"Operator":"And","SubConditions":[{"ConditionName":"ContentContainsSensitiveInformation","Value":[{"Groups":[{"Operator":"Or","Sensitivetypes":[{"Name":"Healthcare","Classifiertype":"MLModel"}]}]}]}]}}}'; Words = "Rule 'R' names the trainable classifier 'Healthcare' without its Id" }
            @{ Case = 'has a classifier without an Id inside a nested condition'; Rule = '{"Name":"R","Workload":"SharePoint","AdvancedRule":{"Condition":{"Operator":"And","SubConditions":[{"Operator":"Or","SubConditions":[{"ConditionName":"ContentContainsSensitiveInformation","Value":[{"Groups":[{"Operator":"Or","Sensitivetypes":[{"Name":"Healthcare","Classifiertype":"MLModel"}]}]}]}]}]}}}'; Words = 'without its Id' }
        ) {
            $Response = Add-Json (Get-TemplateJson -Rules $Rule)
            $Response.StatusCode | Should -Be 400
            $Response.Body.Results | Should -Match ([regex]::Escape($Words))
            $script:Saved.Count | Should -Be 0
            @($script:Logs.Sev) | Should -Be @('Warning')
        }

        It 'saves a rule for a workload the template holds no location for, and says the template can only update an existing policy' {
            $Mail = $script:Rule.Replace('Cards-SPO', 'Cards-EXO').Replace('"SharePoint"', '"Exchange"')
            $Drive = $script:Rule.Replace('Cards-SPO', 'Cards-ODB').Replace('"SharePoint"', '"OneDriveForBusiness"')
            $Response = Add-Json (Get-TemplateJson -Rules "$($script:Rule),$Mail,$Drive")
            $Response.StatusCode | Should -Be 200
            @((Get-SavedTemplate).Rules.Workload) | Should -Be @('SharePoint', 'Exchange', 'OneDriveForBusiness')
            $Response.Body.Results | Should -BeLike "*Rules: 3. Locations: SharePoint. This template holds no location for Exchange, OneDrive, so it can only update an existing policy named 'Contoso cards' and cannot create one."
        }

        It 'names the other conditions of a hand-written template too' {
            $Rule = '{"Name":"Mail-SPO","Workload":"SharePoint","AdvancedRule":{"Version":"1.0","Condition":{"Operator":"And","SubConditions":[{"ConditionName":"DocumentCreatedBy","Value":["alice@clienta.example"]}]}}}'
            (Add-Json (Get-TemplateJson -Rules $Rule)).Body.Results | Should -BeLike '*The rules also use these conditions: DocumentCreatedBy.*'
        }

        It 'saves emails-only overwrite without an Exchange location when a rule is for Exchange, as update-only' {
            $Rule = $script:Rule.Replace('Cards-SPO', 'Cards-EXO').Replace('"SharePoint"', '"Exchange"')
            $Head = '"Name":"Contoso cards","ApplySensitivityLabel":{"DisplayName":"Restricted"},"OverwriteLabel":true,"ApplySensitivityLabelOverwriteWorkloads":"Exchange"'
            $Response = Add-Json (Get-TemplateJson -Rules $Rule -Head $Head)
            $Response.StatusCode | Should -Be 200
            (Get-SavedTemplate).OverwriteLabel | Should -BeTrue
            (Get-SavedTemplate).PSObject.Properties['ExchangeLocation'] | Should -BeNullOrEmpty
            $Response.Body.Results | Should -BeLike "*This template holds no location for Exchange, so it can only update an existing policy named 'Contoso cards' and cannot create one."
        }

        It 'still refuses emails-only overwrite when the only rules are for other workloads' {
            $Head = '"Name":"Contoso cards","ApplySensitivityLabel":{"DisplayName":"Restricted"},"SharePointLocation":["All"],"OverwriteLabel":true,"ApplySensitivityLabelOverwriteWorkloads":"Exchange"'
            $Response = Add-Json (Get-TemplateJson -Head $Head)
            $Response.StatusCode | Should -Be 400
            $Response.Body.Results | Should -BeLike '*needs an ExchangeLocation in the template, or a rule for Exchange*'
            $script:Saved.Count | Should -Be 0
        }

        It 'says nothing about missing locations when every rule''s workload has one' {
            (Add-Json (Get-TemplateJson)).Body.Results | Should -Not -BeLike '*holds no location*'
        }

        It 'answers 400 when two rules share a name, in any letter case' {
            $Second = $script:Rule.Replace('Cards-SPO', 'CARDS-spo')
            $Response = Add-Json (Get-TemplateJson -Rules "$($script:Rule),$Second")
            $Response.StatusCode | Should -Be 400
            $Response.Body.Results | Should -BeLike "Two rules are named 'CARDS-spo'. Microsoft keeps rule names unique across the whole tenant*"
            $script:Saved.Count | Should -Be 0
        }

        It 'answers 403 without saving when the role cannot create shared templates' {
            $script:WriteAccess = $false
            (Add-Json (Get-TemplateJson)).StatusCode | Should -Be 403
            $script:Saved.Count | Should -Be 0
        }

        It 'checks what a capture builds with the same overwrite rules as a pasted template' {
            $script:Policies.Portal.OverwriteLabel = $true
            $script:Policies.Portal.ApplySensitivityLabelOverwriteWorkloads = 'Exchange'
            $Response = Invoke-Capture 'Portal'
            $Response.StatusCode | Should -Be 400
            $Response.Body.Results | Should -BeLike '*needs an ExchangeLocation*'
            $script:Saved.Count | Should -Be 0
        }
    }
}
