# Pester tests for Push-ExecAddAutoSensitivityLabelPolicy: deploying an auto-labeling policy template to one queued tenant

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    Add-Type -Path (Join-Path $RepoRoot 'Shared/CIPPSharp/bin/CIPPSharp.dll') -ErrorAction SilentlyContinue
    $script:FixtureText = Get-Content (Join-Path $RepoRoot 'Tests/Security/Fixtures/AutoLabelDeploy.json') -Raw
    $script:Fixture = $script:FixtureText | ConvertFrom-Json

    $script:Logs = [System.Collections.Generic.List[object]]::new()
    $script:Calls = [System.Collections.Generic.List[object]]::new()
    function Write-LogMessage { param($headers, $API, $tenant, $tenantId, $message, $sev, $LogData) $script:Logs.Add([pscustomobject]@{ Sev = "$sev"; tenant = $tenant; tenantId = $tenantId; message = $message; headers = $headers; LogData = $LogData }) }
    function Get-CippException { param($Exception) [pscustomobject]@{ NormalizedError = "$($Exception.Exception.Message)" } }
    function Get-Tenants { [CmdletBinding()] param($TenantFilter, [switch]$IncludeErrors) foreach ($Tenant in $script:Tenants) { if (-not $TenantFilter -or $Tenant.customerId -eq $TenantFilter) { $Tenant } } }
    function Get-CIPPTenantCapabilities { [CmdletBinding()] param($TenantFilter) $script:LicenceCalls.Add($TenantFilter); if ($script:CapabilitiesFail -contains $TenantFilter) { Write-Error 'The capability table is unavailable.'; return }; [pscustomobject]@{ MIP_S_CLP2 = ($TenantFilter -notin $script:Unlicensed) } }
    function Get-CIPPTextReplacement { param($TenantFilter, $Text) $script:ReplacementCalls.Add([pscustomobject]@{ TenantFilter = $TenantFilter; Text = $Text }); "$Text".Replace('%RestrictedLabel%', "$($script:Variables[$TenantFilter])") }
    function New-ExoRequest {
        [CmdletBinding()]
        param($tenantid, $cmdlet, $cmdParams, [switch]$Compliance, $useSystemMailbox, [switch]$SkipTextReplacement)
        $script:Calls.Add([pscustomobject]@{ tenantid = $tenantid; cmdlet = $cmdlet; cmdParams = $cmdParams; Compliance = [bool]$Compliance })
        if ($cmdlet -like 'Get-*' -and -not $cmdParams.Policy -and $script:ReadFails -contains "$tenantid|$cmdlet") { Write-Error 'Failed to get the Compliance URL, invalid URL - check the Anchor and try again.'; return }
        if ($cmdlet -eq 'Get-Label') { return $script:Reads[$tenantid].Labels }
        if ($cmdlet -eq 'Get-AutoSensitivityLabelPolicy') { return $script:Reads[$tenantid].Policies }
        if ($cmdlet -eq 'Get-AutoSensitivityLabelRule') {
            if ($cmdParams.Policy) {
                if ($script:ReadBackFails -contains $tenantid) { Write-Error 'Get-AutoSensitivityLabelRule timed out.'; return }
                return @($script:Reads[$tenantid].Rules | Where-Object { $_.ParentPolicyName -eq $cmdParams.Policy -and $_.Name -notin $script:Unreadable })
            }
            return $script:Reads[$tenantid].Rules
        }
        if ($script:WriteFails -contains "$tenantid|$cmdlet|$($cmdParams.Name)") { Write-Error "Unable to create advanced rule. Error: Could not find rule pack associated with sensitive information type 'Acme Badge Number'."; return }
        if ($cmdlet -eq 'New-AutoSensitivityLabelRule') {
            $script:Reads[$tenantid].Rules = @($script:Reads[$tenantid].Rules) + @([pscustomobject]@{ Name = $cmdParams.Name; ParentPolicyName = $cmdParams.Policy; Policy = 'x'; LogicalWorkload = $cmdParams.Workload; AdvancedRule = $cmdParams.AdvancedRule })
        }
    }
    foreach ($File in 'Compare-CIPPAutoSensitivityLabelPolicy', 'Set-CIPPAutoSensitivityLabelPolicy', 'Get-CippErrorStatusCode') {
        . (Join-Path $RepoRoot "Modules/CIPPCore/Public/$File.ps1")
    }
    . (Get-ChildItem -Path (Join-Path $RepoRoot 'Modules') -Recurse -Filter 'Push-ExecAddAutoSensitivityLabelPolicy.ps1' -File | Select-Object -First 1 -ExpandProperty FullName)

    ([PSObject].Assembly.GetType('System.Management.Automation.TypeAccelerators')).GetMethod('Add').Invoke(
        $null, @('HttpStatusCode', [System.Net.HttpStatusCode]))
    class HttpResponseContext {
        [int]$StatusCode
        [object]$Body
    }
    $script:Started = [System.Collections.Generic.List[object]]::new()
    function Test-CIPPAccess { param($Request, [switch]$TenantList) @('AllTenants') }
    function New-CippQueueEntry { param($Name, $Link, $Reference, $TotalTasks) @{ PartitionKey = 'CippQueue'; RowKey = 'queue-1' } }
    function Start-CIPPOrchestrator { [CmdletBinding()] param($InputObject) $script:Started.Add($InputObject) }
    function Update-CippQueueEntry { param($RowKey, $Status) }
    . (Join-Path $RepoRoot 'Modules/CIPPHTTP/Public/Entrypoints/HTTP Functions/Security/Compliance-SensitivityLabel/Invoke-AddAutoSensitivityLabelPolicy.ps1')

    $script:Contoso = [pscustomobject]@{ defaultDomainName = 'contoso.onmicrosoft.com'; customerId = '11111111-1111-1111-1111-111111111111' }
    $script:Fabrikam = [pscustomobject]@{ defaultDomainName = 'fabrikam.onmicrosoft.com'; customerId = '22222222-2222-2222-2222-222222222222' }
    $script:Audit = @{ 'x-ms-client-principal' = 'dGVjaA=='; 'x-forwarded-for' = '198.51.100.20' }

    function Copy-Object($Value) { $Value | ConvertTo-Json -Depth 50 | ConvertFrom-Json }
    # The captured template with the label as a variable, for a policy that exists in neither tenant
    function Get-NewTemplate {
        $Template = Copy-Object $script:Fixture.Templates.Regulated
        $Template.Name = 'Brand new'
        $Template.ApplySensitivityLabel = [pscustomobject]@{ DisplayName = '%RestrictedLabel%' }
        foreach ($Rule in $Template.Rules) { $Rule.Name = "$($Rule.Name) new" }
        $Template
    }
    # The task as the endpoint queues it and the runtime hands it over: serialised and read back
    function Invoke-Task($Tenant, $Template) {
        $Task = [pscustomobject]@{ FunctionName = 'ExecAddAutoSensitivityLabelPolicy'; Tenant = $Tenant.defaultDomainName; TenantId = $Tenant.customerId; TemplateJson = ($Template | ConvertTo-Json -Depth 50 -Compress); AuditHeaders = $script:Audit; QueueId = 'queue-1' }
        Push-ExecAddAutoSensitivityLabelPolicy -Item (ConvertTo-Json -InputObject $Task -Depth 10 -Compress | ConvertFrom-Json)
    }
    function Get-WriteCall { @($script:Calls).Where({ $_.cmdlet -notlike 'Get-*' }) }
}

Describe 'Push-ExecAddAutoSensitivityLabelPolicy' {
    BeforeEach {
        $script:Reads = @{}
        foreach ($Tenant in 'contoso.onmicrosoft.com', 'fabrikam.onmicrosoft.com') { $script:Reads[$Tenant] = $script:FixtureText | ConvertFrom-Json }
        $script:Tenants = @($script:Contoso, $script:Fabrikam)
        $script:Variables = @{ 'contoso.onmicrosoft.com' = 'Confidential - Finance'; 'fabrikam.onmicrosoft.com' = 'Public' }
        $script:Unlicensed = @()
        $script:CapabilitiesFail = @()
        $script:ReadFails = @()
        $script:ReadBackFails = @()
        $script:WriteFails = @()
        $script:Unreadable = @()
        $script:Calls.Clear()
        $script:Logs.Clear()
        $script:LicenceCalls = [System.Collections.Generic.List[object]]::new()
        $script:ReplacementCalls = [System.Collections.Generic.List[object]]::new()
    }

    Context 'the task the endpoint queues' {
        It 'deploys the task exactly as the endpoint queued it, through the <Starter> serialiser' -ForEach @(
            @{ Starter = 'Craft' }
            @{ Starter = 'Legacy' }
        ) {
            $script:Started.Clear()
            $Json = Get-NewTemplate | ConvertTo-Json -Depth 50 -Compress
            $Response = Invoke-AddAutoSensitivityLabelPolicy -Request ([pscustomobject]@{
                    Params  = @{ CIPPEndpoint = 'AddAutoSensitivityLabelPolicy' }
                    Headers = @{ 'x-ms-client-principal' = 'dGVjaA==' }
                    Body    = [pscustomobject]@{ PowerShellCommand = $Json; selectedTenants = @([pscustomobject]@{ label = 'c'; value = 'contoso.onmicrosoft.com' }) }
                }) -TriggerMetadata $null
            $Response.StatusCode | Should -Be 202
            $Task = @($script:Started[0].Batch)[0]
            $Serialised = if ($Starter -eq 'Craft') { ConvertTo-Json -InputObject $Task -Depth 10 -Compress } else { [string]($Task | ConvertTo-Json -Depth 10 -Compress) }
            Push-ExecAddAutoSensitivityLabelPolicy -Item ($Serialised | ConvertFrom-Json)
            @($script:Calls.cmdlet).Where({ $_ -eq 'New-AutoSensitivityLabelPolicy' }).Count | Should -Be 1
            @($script:Calls.tenantid | Select-Object -Unique) | Should -Be @('contoso.onmicrosoft.com')
            $script:Logs[-1].Sev | Should -Be 'Info'
            $script:Logs[-1].message | Should -BeLike '*(queue queue-1)'
        }
    }

    Context 'the tenant' {
        It 'deploys to the current domain of a renamed tenant' {
            $script:Tenants = @([pscustomobject]@{ defaultDomainName = 'renamed.example'; customerId = $script:Contoso.customerId })
            $script:Reads['renamed.example'] = $script:FixtureText | ConvertFrom-Json
            $script:Variables['renamed.example'] = 'Confidential - Finance'
            Invoke-Task $script:Contoso (Get-NewTemplate)
            @($script:Calls.tenantid | Select-Object -Unique) | Should -Be @('renamed.example')
            $script:Logs[-1].tenant | Should -Be 'renamed.example'
        }

        It 'fails without calling Microsoft when the tenant is no longer managed, and logs an error' {
            $script:Tenants = @()
            { Invoke-Task $script:Contoso (Get-NewTemplate) } | Should -Throw '*no longer manages it*queue queue-1*'
            $script:Calls.Count | Should -Be 0
            $script:LicenceCalls.Count | Should -Be 0
            @($script:Logs.Sev) | Should -Be @('Error')
            $script:Logs[0].tenantId | Should -Be $script:Contoso.customerId
        }

        It 'logs a tenant lookup error without calling Microsoft' {
            $ErrorActionPreference = 'Continue'
            function Get-Tenants { [CmdletBinding()] param($TenantFilter, [switch]$IncludeErrors) Write-Error 'Table unavailable' }
            { Invoke-Task $script:Contoso (Get-NewTemplate) } | Should -Throw '*could not look up*Table unavailable*queue queue-1*'
            $script:Calls.Count | Should -Be 0
            @($script:Logs.Sev) | Should -Be @('Error')
            $script:Logs[0].LogData.QueueId | Should -Be 'queue-1'
            function Get-Tenants { [CmdletBinding()] param($TenantFilter, [switch]$IncludeErrors) foreach ($Tenant in $script:Tenants) { if (-not $TenantFilter -or $Tenant.customerId -eq $TenantFilter) { $Tenant } } }
        }
    }

    Context 'the licence' {
        It 'fails with a plain message for a tenant without the auto-labeling licence, with no call to Microsoft' {
            $script:Unlicensed = @('contoso.onmicrosoft.com')
            { Invoke-Task $script:Contoso (Get-NewTemplate) } | Should -Throw 'contoso.onmicrosoft.com: Auto-labeling is not available for this tenant, so nothing was written. It needs Microsoft 365 E5, Microsoft 365 E5 Compliance, Microsoft 365 E5 Information Protection and Governance, Office 365 E5 or the Microsoft Purview Suite.'
            $script:Calls.Count | Should -Be 0
            @($script:Logs.Sev) | Should -Be @('Warning')
        }

        It 'checks the tenant''s capabilities, as the list page does' {
            Invoke-Task $script:Contoso (Get-NewTemplate)
            @($script:LicenceCalls) | Should -Be @('contoso.onmicrosoft.com')
        }

        It 'fails with an error, not a licence message, when the capabilities cannot be read, and calls nothing else' {
            $ErrorActionPreference = 'Continue'
            $script:CapabilitiesFail = @('contoso.onmicrosoft.com')
            { Invoke-Task $script:Contoso (Get-NewTemplate) } | Should -Throw "Could not deploy auto-labeling policy 'Brand new' to contoso.onmicrosoft.com: *capability table is unavailable*"
            $script:Calls.Count | Should -Be 0
            @($script:Logs.Sev) | Should -Be @('Error')
            $script:Logs[0].message | Should -Not -BeLike '*not available for this tenant*'
        }
    }

    Context 'the label variable' {
        It 'fills the variable for the tenant of the task, so one template serves two label names' {
            Invoke-Task $script:Contoso (Get-NewTemplate)
            Invoke-Task $script:Fabrikam (Get-NewTemplate)
            @($script:ReplacementCalls.TenantFilter) | Should -Be @('contoso.onmicrosoft.com', 'fabrikam.onmicrosoft.com')
            $Creates = @($script:Calls.Where({ $_.cmdlet -eq 'New-AutoSensitivityLabelPolicy' }))
            $Creates[0].cmdParams.ApplySensitivityLabel | Should -Be 'e0000000-0000-4000-8000-000000000001'
            $Creates[1].cmdParams.ApplySensitivityLabel | Should -Be 'e0000000-0000-4000-8000-000000000002'
        }

        It 'fills the parent of a sublabel too' {
            $Template = Get-NewTemplate
            $Template.ApplySensitivityLabel = [pscustomobject]@{ DisplayName = 'Highly Restricted'; ParentDisplayName = '%RestrictedLabel%' }
            $script:Variables['contoso.onmicrosoft.com'] = 'Confidential'
            Invoke-Task $script:Contoso $Template
            @($script:ReplacementCalls.Text) | Should -Be @('Highly Restricted', '%RestrictedLabel%')
            @($script:Calls.Where({ $_.cmdlet -eq 'New-AutoSensitivityLabelPolicy' }))[0].cmdParams.ApplySensitivityLabel | Should -Be 'e0000000-0000-4000-8000-000000000004'
        }

        It 'fails a tenant where the variable has no value, saying so, and writes nothing' {
            $script:Variables['contoso.onmicrosoft.com'] = ''
            { Invoke-Task $script:Contoso (Get-NewTemplate) } | Should -Throw 'contoso.onmicrosoft.com: The label name in the template holds a variable that has no value for this tenant. Set the variable under custom variables for contoso.onmicrosoft.com.'
            $script:Calls.Count | Should -Be 0
            @($script:Logs.Sev) | Should -Be @('Warning')
        }

        It 'leaves a label name with no variable as it is' {
            $Template = Get-NewTemplate
            $Template.ApplySensitivityLabel = [pscustomobject]@{ DisplayName = 'Confidential - Finance' }
            Invoke-Task $script:Contoso $Template
            @($script:Calls.Where({ $_.cmdlet -eq 'New-AutoSensitivityLabelPolicy' }))[0].cmdParams.ApplySensitivityLabel | Should -Be 'e0000000-0000-4000-8000-000000000001'
        }
    }

    Context 'per tenant' {
        It 'reads the labels, the policies and the rules once each, writes in order, then reads the policy''s rules back once' {
            Invoke-Task $script:Contoso (Get-NewTemplate)
            @($script:Calls.cmdlet) | Should -Be (@('Get-Label', 'Get-AutoSensitivityLabelPolicy', 'Get-AutoSensitivityLabelRule', 'New-AutoSensitivityLabelPolicy') + @('New-AutoSensitivityLabelRule') * 8 + @('Set-AutoSensitivityLabelPolicy', 'Get-AutoSensitivityLabelRule'))
            @($script:Calls.tenantid | Select-Object -Unique) | Should -Be @('contoso.onmicrosoft.com')
            @($script:Calls.Compliance | Select-Object -Unique) | Should -Be @($true)
            $script:Calls[-1].cmdParams.Policy | Should -Be 'Brand new'
        }

        It 'logs the tenant''s result as information with the queue id, the technician''s headers and the tenant id' {
            Invoke-Task $script:Contoso (Get-NewTemplate)
            $Last = $script:Logs[-1]
            $Last.Sev | Should -Be 'Info'
            $Last.message | Should -BeLike "contoso.onmicrosoft.com: Created auto-labeling policy 'Brand new' in simulation for SharePoint and OneDrive with label 'Confidential - Finance' and 8 rules.*Warning: Rule 'Regulated 3 classifier-SPO new' uses the trainable classifier 'Healthcare'*(queue queue-1)"
            $Last.tenant | Should -Be 'contoso.onmicrosoft.com'
            $Last.tenantId | Should -Be $script:Contoso.customerId
            $Last.headers.'x-ms-client-principal' | Should -Be 'dGVjaA=='
            $Last.LogData.QueueId | Should -Be 'queue-1'
            $Last.LogData.Results[0].state | Should -Be 'success'
            @($script:Logs.Sev | Select-Object -Unique) | Should -Be @('Info')
        }

        It 'writes nothing and reads no rules back when everything already matches, and logs information' {
            { Invoke-Task $script:Contoso (Copy-Object $script:Fixture.Templates.Regulated) } | Should -Not -Throw
            Get-WriteCall | Should -BeNullOrEmpty
            @($script:Calls.cmdlet | Select-Object -Unique) | Should -Be @('Get-Label', 'Get-AutoSensitivityLabelPolicy', 'Get-AutoSensitivityLabelRule')
            @($script:Logs.Sev) | Should -Be @('Info')
            $script:Logs[0].message | Should -BeLike "contoso.onmicrosoft.com: Auto-labeling policy 'Regulated data policy' already has everything the template sets; nothing was written.*"
        }

        It 'reads no rules back after a write that touches no rule' {
            $Template = Copy-Object $script:Fixture.Templates.Regulated
            $Template.ApplySensitivityLabel = [pscustomobject]@{ DisplayName = 'Public' }
            Invoke-Task $script:Contoso $Template
            @($script:Calls.cmdlet) | Should -Be @('Get-Label', 'Get-AutoSensitivityLabelPolicy', 'Get-AutoSensitivityLabelRule', 'Set-AutoSensitivityLabelPolicy', 'Set-AutoSensitivityLabelPolicy')
        }

        It 'reads the rules back after a write that changes only an existing rule' {
            $Template = Copy-Object $script:Fixture.Templates.Regulated
            $Template.Rules[3].AdvancedRule.Condition.SubConditions[0].Value[0].Groups[0].Sensitivetypes[0].Confidencelevel = 'High'
            Invoke-Task $script:Contoso $Template
            @($script:Calls.cmdlet) | Should -Be @('Get-Label', 'Get-AutoSensitivityLabelPolicy', 'Get-AutoSensitivityLabelRule', 'Set-AutoSensitivityLabelRule', 'Set-AutoSensitivityLabelPolicy', 'Get-AutoSensitivityLabelRule')
        }

        It 'fails the task for a policy that cannot be written, naming why, with a warning and no write: <Case>' -ForEach @(
            @{ Case = 'narrower than the template'; Edit = { $_.SharePointLocation = @('https://contoso.sharepoint.com/sites/a') }; Message = "contoso.onmicrosoft.com: Nothing was written: in auto-labeling policy 'Regulated data policy', SharePoint is limited to named sites*" }
        ) {
            $script:Reads['contoso.onmicrosoft.com'].Policies[0] | ForEach-Object $Edit
            $Template = Copy-Object $script:Fixture.Templates.Regulated
            $Template.ApplySensitivityLabel = [pscustomobject]@{ DisplayName = 'Public' }
            { Invoke-Task $script:Contoso $Template } | Should -Throw $Message
            Get-WriteCall | Should -BeNullOrEmpty
            @($script:Logs.Sev) | Should -Be @('Warning')
            $script:Logs[0].LogData.Results[0].state | Should -Be 'error'
        }

        It 'writes to a policy that is <Mode> like any other, never sending its mode, and logs what that means as information: <Mode>' -ForEach @(
            @{ Mode = 'Enable'; Starts = 0; Note = 'This policy is on: the change applies at once, without a new simulation.' }
            @{ Mode = 'TestWithoutNotifications'; Starts = 1; Note = 'A new simulation was started: review the results once it has finished, then turn the policy on from Auto-labeling Policies.' }
        ) {
            $script:Reads['contoso.onmicrosoft.com'].Policies[0].Mode = $Mode
            $Template = Copy-Object $script:Fixture.Templates.Regulated
            $Template.ApplySensitivityLabel = [pscustomobject]@{ DisplayName = 'Public' }
            { Invoke-Task $script:Contoso $Template } | Should -Not -Throw
            @(Get-WriteCall).Count | Should -Be (1 + $Starts)
            @(Get-WriteCall | Where-Object { $_.cmdParams.StartSimulation -eq $true }).Count | Should -Be $Starts
            foreach ($Write in Get-WriteCall) { $Write.cmdParams.Contains('Mode') | Should -BeFalse }
            $script:Logs[-1].Sev | Should -Be 'Info'
            $script:Logs[-1].message | Should -BeLike "*$Note (queue queue-1)"
        }

        It 'fails a tenant missing the label, naming it, with nothing written' {
            $script:Variables['contoso.onmicrosoft.com'] = 'Secret'
            { Invoke-Task $script:Contoso (Get-NewTemplate) } | Should -Throw "contoso.onmicrosoft.com: Nothing was written: the label 'Secret' does not exist in this tenant, is a label group or is being deleted. Deploy the label first."
            Get-WriteCall | Should -BeNullOrEmpty
        }

        It 'fails and writes nothing when the <Read> read fails, and logs it as an error' -ForEach @(
            @{ Read = 'Get-Label' }
            @{ Read = 'Get-AutoSensitivityLabelPolicy' }
            @{ Read = 'Get-AutoSensitivityLabelRule' }
        ) {
            $ErrorActionPreference = 'Continue'
            $script:ReadFails = @("contoso.onmicrosoft.com|$Read")
            { Invoke-Task $script:Contoso (Get-NewTemplate) } | Should -Throw "Could not deploy auto-labeling policy 'Brand new' to contoso.onmicrosoft.com: *invalid URL*"
            Get-WriteCall | Should -BeNullOrEmpty
            @($script:Logs.Sev) | Should -Be @('Error')
        }

        It 'lets the next tenant''s task complete after a tenant failed' {
            $script:Unlicensed = @('contoso.onmicrosoft.com')
            { Invoke-Task $script:Contoso (Get-NewTemplate) } | Should -Throw
            { Invoke-Task $script:Fabrikam (Get-NewTemplate) } | Should -Not -Throw
            @($script:Calls.tenantid | Select-Object -Unique) | Should -Be @('fabrikam.onmicrosoft.com')
        }
    }

    Context 'a write that fails' {
        It 'fails the task for a created policy whose rule was refused, saying what was done and what failed, and logs the failure once' {
            $script:WriteFails = @('contoso.onmicrosoft.com|New-AutoSensitivityLabelRule|Regulated 2 health-SPO new')
            { Invoke-Task $script:Contoso (Get-NewTemplate) } | Should -Throw "Created the policy 'Brand new' in simulation, added the rule 'Regulated 1 identifiers-SPO new', then adding the rule 'Regulated 2 health-SPO new' failed in contoso.onmicrosoft.com: this tenant has no sensitive information type named 'Acme Badge Number'; create it first. Deploy again once that is fixed: a deploy adds what is missing."
            @($script:Calls.Where({ $_.cmdlet -like 'New-*Rule' })).Count | Should -Be 2
            @(Get-WriteCall).Count | Should -Be 3
            @($script:Logs.Sev) | Should -Be @('Info', 'Info', 'Error')
        }

        It 'fails the task when the only write fails' {
            $script:WriteFails = @('contoso.onmicrosoft.com|New-AutoSensitivityLabelPolicy|Brand new')
            { Invoke-Task $script:Contoso (Get-NewTemplate) } | Should -Throw "Nothing was written to auto-labeling policy 'Brand new' in contoso.onmicrosoft.com: creating the policy 'Brand new' failed*"
        }
    }

    Context 'reading the rules back after writing' {
        It 'fails the task for a rule Microsoft accepted but cannot read back, and logs an error' {
            $script:Unreadable = @('Regulated 3 classifier-SPO new')
            { Invoke-Task $script:Contoso (Get-NewTemplate) } | Should -Throw "contoso.onmicrosoft.com: Created auto-labeling policy 'Brand new'*But Microsoft accepted the rule 'Regulated 3 classifier-SPO new' in auto-labeling policy 'Brand new' and cannot read it back. This happens when a trainable classifier in the rule does not exist in this tenant: check that the classifier exists there. Microsoft cannot remove such a rule on its own; it removes it only together with its policy, and deleting the policy deletes its other rules too. Do that only when this deploy created the policy or its other rules can be recreated, then deploy again."
            $script:Logs[-1].Sev | Should -Be 'Error'
        }

        It 'reports every unreadable rule' {
            $script:Unreadable = @('Regulated 3 classifier-SPO new', 'Regulated 3 classifier-ODB new')
            { Invoke-Task $script:Contoso (Get-NewTemplate) } | Should -Throw "*the rule 'Regulated 3 classifier-SPO new', 'Regulated 3 classifier-ODB new' in*"
        }

        It 'fails the task when the read-back itself fails, keeping what was written in the message' {
            $ErrorActionPreference = 'Continue'
            $script:ReadBackFails = @('contoso.onmicrosoft.com')
            { Invoke-Task $script:Contoso (Get-NewTemplate) } | Should -Throw "contoso.onmicrosoft.com: Created auto-labeling policy 'Brand new'*The policy's rules could not be read back to check them: *timed out*"
            $script:Logs[-1].Sev | Should -Be 'Error'
        }
    }
}
