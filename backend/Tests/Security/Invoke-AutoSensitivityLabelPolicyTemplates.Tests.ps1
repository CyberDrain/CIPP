# Pester tests for Invoke-ListAutoSensitivityLabelPolicyTemplates and Invoke-RemoveAutoSensitivityLabelPolicyTemplate

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $script:Folder = Join-Path $RepoRoot 'Modules/CIPPHTTP/Public/Entrypoints/HTTP Functions/Security/Compliance-SensitivityLabel'
    $script:Expected = Get-Content (Join-Path $RepoRoot 'Tests/Security/Fixtures/AutoSensitivityLabelExpectedTemplates.json') -Raw | ConvertFrom-Json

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
        $script:Filters.Add($Filter)
        if ($script:TableFails) { Write-Error 'The table could not be read.'; return }
        foreach ($Row in $script:Rows) {
            if ($Filter -match "PartitionKey eq '$($Row.PartitionKey)'" -and ($Filter -notmatch 'RowKey' -or $Filter -match "RowKey eq '$($Row.RowKey)'")) { $Row }
        }
    }
    function Remove-CIPPAzDataTableEntity {
        param($TableName, $Entity, [switch]$Force)
        if ($script:TableFails) { throw 'The table could not be written.' }
        $script:Removed.Add($Entity)
    }
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/ConvertTo-CIPPODataFilterValue.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Get-CippErrorStatusCode.ps1')
    . (Join-Path $script:Folder 'Invoke-ListAutoSensitivityLabelPolicyTemplates.ps1')
    . (Join-Path $script:Folder 'Invoke-RemoveAutoSensitivityLabelPolicyTemplate.ps1')

    $script:First = 'aaaaaaaa-0000-4000-8000-000000000001'
    $script:Second = 'aaaaaaaa-0000-4000-8000-000000000002'
    function Invoke-Endpoint($Name, $Query = @{}, $Body = @{}) {
        $Request = [pscustomobject]@{
            Params  = @{ CIPPEndpoint = $Name }
            Headers = @{}
            Query   = [pscustomobject]$Query
            Body    = [pscustomobject]$Body
        }
        & "Invoke-$Name" -Request $Request -TriggerMetadata $null
    }
    function Get-Functionality($Name) {
        $Ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $script:Folder "Invoke-$Name.ps1"), [ref]$null, [ref]$null)
        $Ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true)[0].GetHelpContent().Functionality.Trim()
    }
}

Describe 'Auto-labeling policy templates' {
    BeforeEach {
        $script:Rows = @(
            [pscustomobject]@{ PartitionKey = 'AutoSensitivityLabelPolicyTemplate'; RowKey = $script:First; JSON = ($script:Expected.Portal | ConvertTo-Json -Depth 100) }
            [pscustomobject]@{ PartitionKey = 'AutoSensitivityLabelPolicyTemplate'; RowKey = $script:Second; JSON = '{"Name":"Alpha emails","ApplySensitivityLabel":{"DisplayName":"All Employees","ParentDisplayName":"Confidential"},"OverwriteLabel":true,"ApplySensitivityLabelOverwriteWorkloads":"Exchange","ExchangeLocation":["All"],"Rules":[{"Name":"Mail-EXO","Workload":"Exchange","Disabled":true,"AdvancedRule":{"Condition":{}}}]}' }
            [pscustomobject]@{ PartitionKey = 'SensitivityLabelPolicyTemplate'; RowKey = 'aaaaaaaa-0000-4000-8000-000000000003'; JSON = '{"Name":"A label policy template"}' }
        )
        $script:Filters = [System.Collections.Generic.List[string]]::new()
        $script:Removed = [System.Collections.Generic.List[object]]::new()
        $script:Logs.Clear()
        $script:TableFails = $false
        $script:WriteAccess = $true
    }

    It '<Name> runs without a tenant' -ForEach @(
        @{ Name = 'ListAutoSensitivityLabelPolicyTemplates' }
        @{ Name = 'RemoveAutoSensitivityLabelPolicyTemplate' }
    ) {
        Get-Functionality $Name | Should -Be 'Entrypoint,AnyTenant'
    }

    Context 'list' {
        It 'lists only auto-labeling policy templates, sorted by policy name, each with its GUID and its template JSON' {
            $Response = Invoke-Endpoint 'ListAutoSensitivityLabelPolicyTemplates'
            $Response.StatusCode | Should -Be 200
            @($Response.Body.Name) | Should -Be @('Alpha emails', 'Contoso Regulated')
            @($Response.Body.GUID) | Should -Be @($script:Second, $script:First)
            $script:Filters | Should -Be @("PartitionKey eq 'AutoSensitivityLabelPolicyTemplate'")
            ($Response.Body[1].JSON | ConvertFrom-Json).Rules.Count | Should -Be 8
            $Response.Body[1].JSON | Should -Be $script:Rows[0].JSON
        }

        It 'shows the label path, rule count, locations and overwrite setting in plain words' {
            $Body = (Invoke-Endpoint 'ListAutoSensitivityLabelPolicyTemplates').Body
            $Body[0].Label | Should -Be 'Confidential / All Employees'
            $Body[0].RuleCount | Should -Be 1
            $Body[0].Locations | Should -Be 'All of Exchange'
            $Body[0].ReplacesExistingLabels | Should -Be 'Replaces lower-priority labels on email, including ones people chose'
            $Body[0].Rules[0].Name | Should -Be 'Mail-EXO'
            $Body[0].Rules[0].Enabled | Should -BeFalse
            $Body[1].Label | Should -Be 'Confidential - Finance'
            $Body[1].RuleCount | Should -Be 8
            $Body[1].Locations | Should -Be 'All of SharePoint and OneDrive'
            $Body[1].ReplacesExistingLabels | Should -Be 'Replaces lower-priority labels everywhere, including ones people chose'
            $Body[1].Rules[0].Enabled | Should -BeTrue
        }

        It 'describes locations by how many a template keeps: <Held>' -ForEach @(
            @{ Held = 'three'; Locations = '"ExchangeLocation":["All"],"SharePointLocation":["All"],"OneDriveLocation":["All"],'; Words = 'All of Exchange, SharePoint and OneDrive' }
            @{ Held = 'none'; Locations = ''; Words = 'None kept: this template can only update an existing policy' }
        ) {
            $script:Rows = @([pscustomobject]@{ PartitionKey = 'AutoSensitivityLabelPolicyTemplate'; RowKey = $script:First; JSON = "{`"Name`":`"P`",$Locations`"ApplySensitivityLabel`":{`"DisplayName`":`"R`"},`"Rules`":[]}" })
            $Row = (Invoke-Endpoint 'ListAutoSensitivityLabelPolicyTemplates').Body[0]
            $Row.Locations | Should -Be $Words
            $Row.ReplacesExistingLabels | Should -Be 'Replaces only lower-priority labels applied automatically'
            $Row.RuleCount | Should -Be 0
        }

        It 'counts no rules for a template without Rules' {
            $script:Rows = @([pscustomobject]@{ PartitionKey = 'AutoSensitivityLabelPolicyTemplate'; RowKey = $script:First; JSON = '{"Name":"P","ApplySensitivityLabel":{"DisplayName":"R"}}' })
            $Row = (Invoke-Endpoint 'ListAutoSensitivityLabelPolicyTemplates').Body[0]
            $Row.RuleCount | Should -Be 0
            @($Row.Rules).Count | Should -Be 0
        }

        It 'returns only the template with the requested ID' {
            $Response = Invoke-Endpoint 'ListAutoSensitivityLabelPolicyTemplates' @{ ID = $script:First }
            @($Response.Body).Count | Should -Be 1
            $Response.Body[0].Name | Should -Be 'Contoso Regulated'
        }

        It 'returns an empty list when nothing is saved' {
            $script:Rows = @()
            $Response = Invoke-Endpoint 'ListAutoSensitivityLabelPolicyTemplates'
            $Response.StatusCode | Should -Be 200
            @($Response.Body).Count | Should -Be 0
        }

        It 'answers 500, not an empty list, when the table cannot be read' {
            $ErrorActionPreference = 'Continue'
            $script:TableFails = $true
            $Response = Invoke-Endpoint 'ListAutoSensitivityLabelPolicyTemplates'
            $Response.StatusCode | Should -Be 500
            $Response.Body.Results | Should -BeLike 'Could not read the auto-labeling policy templates:*'
        }
    }

    Context 'remove' {
        It 'deletes the template with the given ID and logs it globally' {
            $Response = Invoke-Endpoint 'RemoveAutoSensitivityLabelPolicyTemplate' -Body @{ ID = $script:First }
            $Response.StatusCode | Should -Be 200
            $Response.Body.Results | Should -Be "Deleted auto-labeling policy template $($script:First). Auto-labeling policies in tenants are not changed."
            $script:Removed.Count | Should -Be 1
            $script:Removed[0].RowKey | Should -Be $script:First
            $script:Removed[0].PartitionKey | Should -Be 'AutoSensitivityLabelPolicyTemplate'
            @($script:Logs.Sev) | Should -Be @('Info')
            $script:Logs[0].tenant | Should -Be 'Global'
        }

        It 'answers 400 without a write for an ID that is not a GUID' {
            (Invoke-Endpoint 'RemoveAutoSensitivityLabelPolicyTemplate' -Body @{ ID = "x' or PartitionKey ne '" }).StatusCode | Should -Be 400
            $script:Removed.Count | Should -Be 0
            @($script:Logs.Sev) | Should -Be @('Warning')
        }

        It 'answers 403 without a read or write for a role limited to specific tenants' {
            $script:WriteAccess = $false
            (Invoke-Endpoint 'RemoveAutoSensitivityLabelPolicyTemplate' -Body @{ ID = $script:First }).StatusCode | Should -Be 403
            $script:Filters.Count | Should -Be 0
            $script:Removed.Count | Should -Be 0
        }

        It 'answers 404 for a template that does not exist, including one of another kind' {
            (Invoke-Endpoint 'RemoveAutoSensitivityLabelPolicyTemplate' -Body @{ ID = 'aaaaaaaa-0000-4000-8000-000000000003' }).StatusCode | Should -Be 404
            $script:Removed.Count | Should -Be 0
            @($script:Logs.Sev) | Should -Be @('Warning')
        }

        It 'answers 500 without deleting and logs an error when the table cannot be read' {
            $ErrorActionPreference = 'Continue'
            $script:TableFails = $true
            $Response = Invoke-Endpoint 'RemoveAutoSensitivityLabelPolicyTemplate' -Body @{ ID = $script:First }
            $Response.StatusCode | Should -Be 500
            $script:Removed.Count | Should -Be 0
            @($script:Logs.Sev) | Should -Be @('Error')
        }
    }
}
