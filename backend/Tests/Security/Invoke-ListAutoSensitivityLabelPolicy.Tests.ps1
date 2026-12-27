# Pester tests for Invoke-ListAutoSensitivityLabelPolicy

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $Path = Join-Path $RepoRoot 'Modules/CIPPHTTP/Public/Entrypoints/HTTP Functions/Security/Compliance-SensitivityLabel'
    Add-Type -Path (Join-Path $RepoRoot 'Shared/CIPPSharp/bin/CIPPSharp.dll') -ErrorAction SilentlyContinue

    ([PSObject].Assembly.GetType('System.Management.Automation.TypeAccelerators')).GetMethod('Add').Invoke(
        $null, @('HttpStatusCode', [System.Net.HttpStatusCode]))

    class HttpResponseContext {
        [int]$StatusCode
        [object]$Body
    }

    function Get-NormalizedError { param($Message) $Message }
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Get-CIPPTenantCapabilities.ps1')
    function New-ExoRequest {
        [CmdletBinding()]
        param($tenantid, $cmdlet, $cmdParams, [switch]$Compliance)
        $script:Reads.Add($cmdlet)
        if ($cmdlet -eq 'Get-AutoSensitivityLabelPolicy') { $script:PolicyParams = $cmdParams }
        if ($cmdlet -eq $script:FailCmdlet -and $script:ReadMode -eq 'Throw') { throw 'The request was refused by Microsoft.' }
        if ($cmdlet -eq $script:FailCmdlet -and $script:ReadMode -eq 'WriteError') { Write-Error 'Failed to get the Compliance URL for contoso.onmicrosoft.com, invalid URL - check the Anchor and try again.'; return }
        switch ($cmdlet) {
            'Get-Label' { $script:Labels }
            'Get-AutoSensitivityLabelPolicy' { $script:Policies }
            'Get-AutoSensitivityLabelRule' { $script:Rules }
        }
    }
    . (Join-Path $Path 'Invoke-ListAutoSensitivityLabelPolicy.ps1')
    $script:Fixture = Get-Content (Join-Path $PSScriptRoot 'Fixtures/AutoLabelReads.json') -Raw | ConvertFrom-Json

    function Get-Rows {
        $Request = [pscustomobject]@{ Query = [pscustomobject]@{ tenantFilter = 'contoso.onmicrosoft.com' } }
        $script:Response = Invoke-ListAutoSensitivityLabelPolicy -Request $Request -TriggerMetadata $null
        $Rows = @{}
        foreach ($Row in $script:Response.Body) { if ($Row.Name) { $Rows[$Row.Name] = $Row } }
        $Rows
    }
    function New-Policy([hashtable]$Fields) {
        $Policy = [ordered]@{ Name = 'Policy'; Guid = 'aaaaaaaa-0000-0000-0000-000000000001'; Mode = 'TestWithoutNotifications'; ApplySensitivityLabel = 'Public'; Priority = 0; TestModeStatus = 'NotCompleted'; LastSimulationCompletionDate = $null; ItemsMatchedDuringTestMode = 0 }
        foreach ($Key in $Fields.Keys) { $Policy[$Key] = $Fields[$Key] }
        [pscustomobject]$Policy
    }
    function New-Rule([string]$Name, [string]$AdvancedRule, [hashtable]$Fields = @{}) {
        $Rule = [ordered]@{ Name = $Name; Policy = 'aaaaaaaa-0000-0000-0000-000000000001'; ParentPolicyName = 'Policy'; LogicalWorkload = 'SharePoint'; Workload = 'Exchange, SharePoint, OneDriveForBusiness, EndpointDevices'; Disabled = $false; AdvancedRule = $AdvancedRule }
        foreach ($Key in $Fields.Keys) { $Rule[$Key] = $Fields[$Key] }
        [pscustomobject]$Rule
    }
    function Get-Conditions([string]$AdvancedRule) {
        $script:Policies = @(New-Policy @{})
        $script:Rules = @(New-Rule 'Rule' $AdvancedRule)
        @((Get-Rows)['Policy'].Rules[0].Conditions)
    }
}

Describe 'Invoke-ListAutoSensitivityLabelPolicy' {
    BeforeEach {
        $script:ReadMode = 'Ok'
        $script:FailCmdlet = $null
        Mock Get-CIPPTenantCapabilities { [pscustomobject]@{ MIP_S_CLP2 = $true } }
        $script:Reads = [System.Collections.Generic.List[string]]::new()
        $script:Labels = $script:Fixture.Labels
        $script:Policies = @()
        $script:Rules = @()
        $script:PolicyParams = $null
    }

    Context 'saved Purview reads' {
        BeforeEach {
            $script:Policies = $script:Fixture.Policies
            $script:Rules = $script:Fixture.Rules
            $script:Rows = Get-Rows
        }

        It 'shows a portal policy with its eight rules, the real workload of each and the conditions in words' {
            $Row = $script:Rows['Contoso Portal']
            $Row.Status | Should -Be 'Simulation'
            $Row.Mode | Should -Be 'TestWithoutNotifications'
            $Row.Label | Should -Be 'Confidential - Finance'
            $Row.Exchange | Should -Be 'Not included'
            $Row.SharePoint | Should -Be 'All'
            $Row.OneDrive | Should -Be 'All'
            $Row.ReplacesExistingLabels | Should -Be 'Replaces lower-priority labels everywhere, including ones people chose'
            $Row.RuleCount | Should -Be 8
            $Row.RulesSummary | Should -Be '8 rules (SharePoint, OneDrive)'
            @($Row.Rules.Workload | Sort-Object -Unique) | Should -Be @('OneDrive', 'SharePoint')
            $Identifiers = $Row.Rules[0]
            $Identifiers.Name | Should -Be 'Contoso Portal Rule 1 identifiers-SPO'
            $Identifiers.Enabled | Should -BeTrue
            $Identifiers.Conditions | Should -Be @('Contains any of: Credit Card Number (High confidence), U.S. Bank Account Number (Medium confidence), U.S. / U.K. Passport Number (Medium confidence), U.S. Driver''s License Number (Medium confidence), U.S. Individual Taxpayer Identification Number (ITIN) (Medium confidence), U.S. Social Security Number (SSN) (Medium confidence)')
            $Row.Rules[2].Conditions | Should -Be @('Contains: Healthcare (trainable classifier)')
            $Row.Rules[7].Name | Should -Be 'Contoso Portal Rule 4 SSN low-ODB'
            $Row.RulesInWords[0] | Should -Be 'Contoso Portal Rule 1 identifiers-SPO (SharePoint)'
            $Row.RulesInWords[1] | Should -BeLike '  Contains any of: Credit Card Number (High confidence)*'
        }

        It 'shows the simulation fields and Priority of the list read' {
            $Row = $script:Rows['Contoso Portal']
            $Row.Priority | Should -Be $script:Fixture.Policies[0].Priority
            $Row.SimulationStatus | Should -Be 'Simulation running or not started'
            $Row.SimulationCompleted | Should -BeFalse
            $Row.LastSimulationCompletionDate | Should -BeNullOrEmpty
            $Row.ItemsMatchedInSimulation | Should -BeNullOrEmpty
        }

        It 'shows a policy made with the cmdlet: flat conditions with lowercase keys and text counts, and a document condition by its name' {
            $Row = $script:Rows['Contoso Shape']
            $Row.Label | Should -Be 'Project - Falcon'
            $Row.RuleCount | Should -Be 4
            $Row.Rules[0].Conditions | Should -Be @(
                'All of these:'
                '  Contains any of: U.S. Social Security Number (SSN) (Medium confidence), Credit Card Number (High confidence)'
                '  ContentExtensionMatchesWords: contosonevermatch'
            )
            $Row.Rules[1].Conditions[1] | Should -Be '  Contains any of: U.S. Social Security Number (SSN) (High confidence), U.S. Individual Taxpayer Identification Number (ITIN) (Medium confidence)'
            $Row.ReplacesExistingLabels | Should -Be 'Replaces only lower-priority labels applied automatically'
        }

        It 'shows an Exchange policy that replaces labels on email only' {
            $Row = $script:Rows['Contoso Portal Email']
            $Row.Exchange | Should -Be 'All'
            $Row.SharePoint | Should -Be 'Not included'
            $Row.ReplacesExistingLabels | Should -Be 'Replaces lower-priority labels on email, including ones people chose'
            $Row.Rules[0].Workload | Should -Be 'Exchange'
            $Row.RulesSummary | Should -Be '1 rule (Exchange)'
            $Row.SimulationStatus | Should -Be 'Simulation finished'
            $Row.SimulationCompleted | Should -BeTrue
            $Row.LastSimulationCompletionDate | Should -BeNullOrEmpty
            $Row.ItemsMatchedInSimulation | Should -Be 0
        }

        It 'shows a policy with no rules' {
            $Row = $script:Rows['Contoso Label']
            $Row.RuleCount | Should -Be 0
            $Row.RulesSummary | Should -Be 'No rules'
            @($Row.Rules).Count | Should -Be 0
            @($Row.RulesInWords).Count | Should -Be 0
        }

        It 'puts a rule only under its own policy' {
            $script:Rows['Contoso On Probe'].RuleCount | Should -Be 1
            $script:Rows['Contoso On Probe'].Rules[0].Name | Should -Be 'Contoso On Probe Rule'
        }
    }

    It 'makes three reads however many policies there are, and asks for the simulation results with the policies' {
        $script:Policies = @((New-Policy @{ Name = 'One'; Guid = 'aaaaaaaa-0000-0000-0000-000000000001' }), (New-Policy @{ Name = 'Two'; Guid = 'aaaaaaaa-0000-0000-0000-000000000002' }))
        $null = Get-Rows
        @($script:Reads | Sort-Object) | Should -Be @('Get-AutoSensitivityLabelPolicy', 'Get-AutoSensitivityLabelRule', 'Get-Label')
        $script:PolicyParams.Count | Should -Be 1
        $script:PolicyParams.IncludeTestModeResults | Should -BeTrue
    }

    It 'counts a simulation as finished only when Microsoft reports <Status>, whatever the completion date <Date>' -ForEach @(
        @{ Status = 'Completed'; Date = $null; Finished = $true }
        @{ Status = 'NotCompleted'; Date = '2026-12-22T09:15:00Z'; Finished = $false }
        @{ Status = 'Completed'; Date = '2026-12-22T09:15:00Z'; Finished = $true }
        @{ Status = 'NotCompleted'; Date = $null; Finished = $false }
        @{ Status = 'JobSubmissionFailed'; Date = $null; Finished = $false }
        @{ Status = $null; Date = $null; Finished = $false }
    ) {
        $script:Policies = @(New-Policy @{ TestModeStatus = $Status; LastSimulationCompletionDate = $Date })
        (Get-Rows)['Policy'].SimulationCompleted | Should -Be $Finished
    }

    It 'says in words that a simulation could not start' {
        $script:Policies = @(New-Policy @{ TestModeStatus = 'JobSubmissionFailed' })
        $Row = (Get-Rows)['Policy']
        $Row.SimulationStatus | Should -Be 'Simulation could not start'
        $Row.SimulationCompleted | Should -BeFalse
    }

    It 'shows a finished simulation with its date and the items it matched' {
        $script:Policies = @(New-Policy @{ TestModeStatus = 'Completed'; LastSimulationCompletionDate = '2026-12-22T09:15:00Z'; ItemsMatchedDuringTestMode = 42 })
        $Row = (Get-Rows)['Policy']
        $Row.SimulationStatus | Should -Be 'Simulation finished'
        $Row.SimulationCompleted | Should -BeTrue
        $Row.LastSimulationCompletionDate | Should -Be '2026-12-22T09:15:00Z'
        $Row.ItemsMatchedInSimulation | Should -Be 42
    }

    It 'shows matched items only once the simulation has finished' {
        $script:Policies = @(New-Policy @{ TestModeStatus = 'NotCompleted'; ItemsMatchedDuringTestMode = 7 })
        (Get-Rows)['Policy'].ItemsMatchedInSimulation | Should -BeNullOrEmpty
    }

    It 'shows the mode <Mode> as <Words>' -ForEach @(
        @{ Mode = 'TestWithoutNotifications'; Words = 'Simulation' }
        @{ Mode = 'Enable'; Words = 'On' }
        @{ Mode = 'Disable'; Words = 'Off' }
        @{ Mode = 'PendingDeletion'; Words = 'Being deleted' }
        @{ Mode = 'SomethingNew'; Words = 'SomethingNew' }
    ) {
        $script:Policies = @(New-Policy @{ Mode = $Mode })
        $Row = (Get-Rows)['Policy']
        $Row.Status | Should -Be $Words
        $Row.Mode | Should -Be $Mode
    }

    It 'resolves the label from the label''s name and shows a sublabel under its parent' {
        $script:Labels = @(
            [pscustomobject]@{ DisplayName = 'Public'; Name = 'defa4170-0d19-0005-0001-bc88714345d2'; Guid = '10000000-0000-0000-0000-000000000000'; ImmutableId = '10000000-0000-0000-0000-000000000000' }
            [pscustomobject]@{ DisplayName = 'Confidential'; Name = 'Confidential'; Guid = '20000000-0000-0000-0000-000000000000'; ImmutableId = '20000000-0000-0000-0000-000000000000' }
            [pscustomobject]@{ DisplayName = 'All Employees'; Name = 'Confidential-AllEmployees'; Guid = '21000000-0000-0000-0000-000000000000'; ImmutableId = '21000000-0000-0000-0000-000000000000'; ParentId = '20000000-0000-0000-0000-000000000000' }
        )
        $script:Policies = @(
            New-Policy @{ Name = 'Plain'; Guid = 'aaaaaaaa-0000-0000-0000-000000000001'; ApplySensitivityLabel = 'defa4170-0d19-0005-0001-bc88714345d2'; LabelDisplayName = 'Public' }
            New-Policy @{ Name = 'Child'; Guid = 'aaaaaaaa-0000-0000-0000-000000000002'; ApplySensitivityLabel = 'Confidential-AllEmployees'; LabelDisplayName = 'All Employees' }
            New-Policy @{ Name = 'Deleted'; Guid = 'aaaaaaaa-0000-0000-0000-000000000003'; ApplySensitivityLabel = 'Removed-Label'; LabelDisplayName = 'Removed label' }
        )
        $Rows = Get-Rows
        $Rows['Plain'].Label | Should -Be 'Public'
        $Rows['Child'].Label | Should -Be 'Confidential / All Employees'
        $Rows['Deleted'].Label | Should -Be 'Removed label'
    }

    It 'describes the <Field> locations as <Words>' -ForEach @(
        @{ Fields = @{ SharePointLocation = @('All') }; Field = 'SharePoint'; Words = 'All' }
        @{ Fields = @{ SharePointLocation = @('All'); SharePointLocationException = @('https://contoso.sharepoint.com/sites/a', 'https://contoso.sharepoint.com/sites/b') }; Field = 'SharePoint'; Words = 'All except 2' }
        @{ Fields = @{ SharePointLocation = @('https://contoso.sharepoint.com/sites/a') }; Field = 'SharePoint'; Words = '1 site' }
        @{ Fields = @{ SharePointLocation = @('https://contoso.sharepoint.com/sites/a', 'https://contoso.sharepoint.com/sites/b', 'https://contoso.sharepoint.com/sites/c') }; Field = 'SharePoint'; Words = '3 sites' }
        @{ Fields = @{ OneDriveLocation = @('a@contoso.com', 'b@contoso.com') }; Field = 'OneDrive'; Words = '2 accounts' }
        @{ Fields = @{ OneDriveLocation = @('a@contoso.com') }; Field = 'OneDrive'; Words = '1 account' }
        @{ Fields = @{ ExchangeLocation = @('All'); ExchangeLocationException = @('a@contoso.com') }; Field = 'Exchange'; Words = 'All except 1' }
        @{ Fields = @{}; Field = 'Exchange'; Words = 'Not included' }
    ) {
        $script:Policies = @(New-Policy $Fields)
        (Get-Rows)['Policy'].$Field | Should -Be $Words
    }

    It 'lists adaptive scopes, sender filters and administrative units when present' {
        $script:Policies = @(New-Policy @{
                SharePointAdaptiveScopes = @('Finance sites'); ExchangeSender = @('alerts@contoso.com'); ExchangeSenderMemberOfException = @('Executives')
                PolicyRBACScopes = @('bbbbbbbb-0000-0000-0000-000000000001')
            })
        $Row = (Get-Rows)['Policy']
        $Row.AdaptiveScopes | Should -Be @('SharePoint: Finance sites')
        $Row.SenderFilters | Should -Be @('Only mail from: alerts@contoso.com', 'Not mail from members of: Executives')
        $Row.AdministrativeUnits | Should -Be @('bbbbbbbb-0000-0000-0000-000000000001')
        $Plain = (New-Policy @{ Guid = 'aaaaaaaa-0000-0000-0000-000000000002'; Name = 'Plain' })
        $script:Policies = @($Plain)
        $PlainRow = (Get-Rows)['Plain']
        @($PlainRow.AdaptiveScopes).Count | Should -Be 0
        @($PlainRow.SenderFilters).Count | Should -Be 0
        @($PlainRow.AdministrativeUnits).Count | Should -Be 0
    }

    It 'shows administrative units from <Case>' -ForEach @(
        @{ Case = 'PolicyConstraints as JSON text'; Fields = @{ PolicyConstraints = '{"AdministrativeUnit":["bbbbbbbb-0000-0000-0000-000000000001"]}' }; Expected = @('bbbbbbbb-0000-0000-0000-000000000001') }
        @{ Case = 'PolicyConstraints as an object'; Fields = @{ PolicyConstraints = [pscustomobject]@{ AdministrativeUnit = @('bbbbbbbb-0000-0000-0000-000000000001') } }; Expected = @('bbbbbbbb-0000-0000-0000-000000000001') }
        @{ Case = 'both fields, listed once'; Fields = @{ PolicyRBACScopes = @('bbbbbbbb-0000-0000-0000-000000000001'); PolicyConstraints = '{"AdministrativeUnit":["bbbbbbbb-0000-0000-0000-000000000001","bbbbbbbb-0000-0000-0000-000000000002"]}' }; Expected = @('bbbbbbbb-0000-0000-0000-000000000001', 'bbbbbbbb-0000-0000-0000-000000000002') }
        @{ Case = 'empty PolicyConstraints'; Fields = @{ PolicyConstraints = '{"AdministrativeUnit":[]}' }; Expected = @() }
        @{ Case = 'unreadable PolicyConstraints'; Fields = @{ PolicyConstraints = 'not json' }; Expected = @() }
    ) {
        $script:Policies = @(New-Policy $Fields)
        @((Get-Rows)['Policy'].AdministrativeUnits) | Should -Be $Expected
    }

    It 'shows OneDrive sharing filters in words and says the OneDrive location is filtered' {
        $script:Policies = @(New-Policy @{
                OneDriveLocation = @('All'); OneDriveSharedBy = @('a@contoso.com', 'b@contoso.com'); OneDriveSharedByMemberOf = @('Finance')
                ExceptIfOneDriveSharedBy = @('ceo@contoso.com'); ExceptIfOneDriveSharedByMemberOf = @('Executives')
            })
        $Row = (Get-Rows)['Policy']
        $Row.SenderFilters | Should -Be @(
            'Only items shared by: a@contoso.com, b@contoso.com'
            'Only items shared by members of: Finance'
            'Not items shared by: ceo@contoso.com'
            'Not items shared by members of: Executives'
        )
        $Row.OneDrive | Should -Be 'All (only items shared by certain people)'
        $Unfiltered = (New-Policy @{ OneDriveLocation = @('All'); Guid = 'aaaaaaaa-0000-0000-0000-000000000002'; Name = 'Plain' })
        $script:Policies = @($Unfiltered)
        (Get-Rows)['Plain'].OneDrive | Should -Be 'All'
    }

    It 'words the overwrite pair <Workloads> with OverwriteLabel <Overwrite> as <Words>' -ForEach @(
        @{ Overwrite = $false; Workloads = 'Exchange, SharePoint, OneDriveForBusiness'; Words = 'Replaces lower-priority labels everywhere, including ones people chose' }
        @{ Overwrite = $false; Workloads = 'OneDriveForBusiness,Exchange,SharePoint'; Words = 'Replaces lower-priority labels everywhere, including ones people chose' }
        @{ Overwrite = $false; Workloads = @('SharePoint', 'OneDriveForBusiness', 'Exchange'); Words = 'Replaces lower-priority labels everywhere, including ones people chose' }
        @{ Overwrite = $true; Workloads = 'Exchange'; Words = 'Replaces lower-priority labels on email, including ones people chose' }
        @{ Overwrite = $false; Workloads = 'None'; Words = 'Replaces only lower-priority labels applied automatically' }
        @{ Overwrite = $false; Workloads = 'Exchange'; Words = 'Replaces only lower-priority labels applied automatically' }
        @{ Overwrite = $true; Workloads = 'None'; Words = 'Replaces only lower-priority labels applied automatically' }
        @{ Overwrite = $false; Workloads = $null; Words = 'Replaces only lower-priority labels applied automatically' }
    ) {
        $script:Policies = @(New-Policy @{ OverwriteLabel = $Overwrite; ApplySensitivityLabelOverwriteWorkloads = $Workloads })
        (Get-Rows)['Policy'].ReplacesExistingLabels | Should -Be $Words
    }

    Context 'conditions in words' {
        It 'renders information types with their confidence level and a count only when it is not 1 to any, whether counts are numbers or text' {
            Get-Conditions '{"Version":"1.0","Condition":{"Operator":"And","SubConditions":[{"ConditionName":"ContentContainsSensitiveInformation","Value":[{"Operator":"And","Groups":[{"Name":"Default","Operator":"Or","Sensitivetypes":[{"Name":"A","Id":"1","Mincount":1,"Maxcount":-1,"Confidencelevel":"High"},{"Name":"B","Id":"2","Mincount":"5","Maxcount":"-1","Confidencelevel":"Low"},{"Name":"C","Id":"3","Mincount":2,"Maxcount":4,"Confidencelevel":"Medium"},{"Name":"D","Id":"4","Mincount":"3","Maxcount":"3"},{"Name":"E","Id":"5","Mincount":1,"Maxcount":1}]}]}]}]}}' |
                Should -Be @('Contains any of: A (High confidence), B (Low confidence, 5 or more instances), C (Medium confidence, 2 to 4 instances), D (exactly 3 instances), E (exactly 1 instance)')
        }

        It 'renders All of, Any of and Except in words with their members indented' {
            Get-Conditions '{"Version":"1.0","Condition":{"Operator":"And","SubConditions":[{"ConditionName":"ContentContainsSensitiveInformation","Value":[{"Operator":"And","Groups":[{"Name":"G1","Operator":"And","Sensitivetypes":[{"Name":"A","Id":"1","Confidencelevel":"High"},{"Name":"B","Id":"2","Confidencelevel":"High"}]},{"Name":"G2","Operator":"Or","Sensitivetypes":[{"Name":"C","Id":"3","Confidencelevel":"Low"}]}]}]},{"Operator":"Not","SubConditions":[{"Operator":"Or","SubConditions":[{"ConditionName":"DocumentNameMatchesWords","Value":["draft","copy"]},{"ConditionName":"DocumentIsPasswordProtected","Value":true}]}]}]}}' |
                Should -Be @(
                'All of these:'
                '  All of these:'
                '    Contains all of: A (High confidence), B (High confidence)'
                '    Contains: C (Low confidence)'
                '  Except:'
                '    Any of these:'
                '      DocumentNameMatchesWords: draft, copy'
                '      DocumentIsPasswordProtected: True'
            )
        }

        It 'renders a classifier as a trainable classifier with no confidence or count' {
            Get-Conditions '{"Version":"1.0","Condition":{"Operator":"And","SubConditions":[{"ConditionName":"ContentContainsSensitiveInformation","Value":[{"Groups":[{"Name":"Default","Operator":"Or","Sensitivetypes":[{"Name":"Healthcare","Id":"dcbada08-65bf-4561-b140-25d8fee4d143","Classifiertype":"MLModel"}]}],"Operator":"And"}]}]}}' |
                Should -Be @('Contains: Healthcare (trainable classifier)')
        }

        It 'reads keys written in any case' {
            Get-Conditions '{"version":"1.0","condition":{"operator":"and","subconditions":[{"conditionname":"ContentContainsSensitiveInformation","value":[{"groups":[{"name":"Default","operator":"Or","sensitivetypes":[{"name":"A","id":"1","confidencelevel":"High","mincount":"1","maxcount":"-1"}]}],"operator":"And"}]}]}}' |
                Should -Be @('Contains: A (High confidence)')
        }

        It 'shows no conditions for a rule without an AdvancedRule and keeps it in the rule list' {
            $Conditions = Get-Conditions $null
            $Conditions.Count | Should -Be 0
            $script:Response.Body[0].RuleCount | Should -Be 1
        }
    }

    It 'shows a turned-off rule as off and attaches rules by policy name when no policy GUID is given' {
        $script:Policies = @(New-Policy @{})
        $script:Rules = @(New-Rule 'Off rule' $null @{ Policy = $null; Disabled = $true; LogicalWorkload = 'OneDriveForBusiness' })
        $Row = (Get-Rows)['Policy']
        $Row.Rules[0].Enabled | Should -BeFalse
        $Row.Rules[0].Workload | Should -Be 'OneDrive'
        $Row.RulesInWords[0] | Should -Be 'Off rule (OneDrive, turned off)'
    }

    It 'answers 200 with no rows when the tenant has no policies' {
        $script:Policies = $null
        $null = Get-Rows
        $script:Response.StatusCode | Should -Be 200
        @($script:Response.Body).Count | Should -Be 0
    }

    It 'answers 400 with the licences that include auto-labeling and makes no Purview call when the tenant lacks MIP_S_CLP2' {
        Mock Get-CIPPTenantCapabilities { [pscustomobject]@{ MIP_S_CLP1 = $true } }
        $script:Policies = @(New-Policy @{})
        $null = Get-Rows
        $script:Response.StatusCode | Should -Be 400
        $script:Response.Body[0] | Should -BeLike '*Microsoft 365 E5*Microsoft 365 E5 Compliance*Microsoft 365 E5 Information Protection and Governance*Office 365 E5*Microsoft Purview Suite*'
        Should -Invoke Get-CIPPTenantCapabilities -Times 1 -Exactly -ParameterFilter { $TenantFilter -eq 'contoso.onmicrosoft.com' }
        $script:Reads.Count | Should -Be 0
    }

    It 'reports a failed licence lookup as a read error without claiming a licence is missing' {
        Mock Get-CIPPTenantCapabilities { throw 'AADSTS53003: blocked by Conditional Access' }
        $null = Get-Rows
        $script:Response.StatusCode | Should -Be 500
        $script:Response.Body[0] | Should -BeLike '*Conditional Access*'
        $script:Response.Body[0] | Should -Not -BeLike '*Microsoft 365 E5*'
        $script:Reads.Count | Should -Be 0
    }

    It 'answers 500 with the reason, never an empty table, when <FailCmdlet> fails (<ReadMode>)' -ForEach @(
        @{ FailCmdlet = 'Get-Label'; ReadMode = 'Throw' }
        @{ FailCmdlet = 'Get-Label'; ReadMode = 'WriteError' }
        @{ FailCmdlet = 'Get-AutoSensitivityLabelPolicy'; ReadMode = 'Throw' }
        @{ FailCmdlet = 'Get-AutoSensitivityLabelPolicy'; ReadMode = 'WriteError' }
        @{ FailCmdlet = 'Get-AutoSensitivityLabelRule'; ReadMode = 'Throw' }
        @{ FailCmdlet = 'Get-AutoSensitivityLabelRule'; ReadMode = 'WriteError' }
    ) {
        $script:Policies = @(New-Policy @{})
        $script:FailCmdlet = $FailCmdlet
        $script:ReadMode = $ReadMode
        $null = Get-Rows
        $script:Response.StatusCode | Should -Be 500
        @($script:Response.Body).Count | Should -Be 1
        $script:Response.Body[0] | Should -Not -BeNullOrEmpty
    }
}
