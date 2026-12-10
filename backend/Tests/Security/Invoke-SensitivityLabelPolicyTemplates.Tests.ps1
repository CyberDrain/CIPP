# Pester tests for Invoke-ListSensitivityLabelPolicyTemplates and Invoke-RemoveSensitivityLabelPolicyTemplate

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $script:Folder = Join-Path $RepoRoot 'Modules/CIPPHTTP/Public/Entrypoints/HTTP Functions/Security/Compliance-SensitivityLabel'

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
    . (Join-Path $script:Folder 'Invoke-ListSensitivityLabelPolicyTemplates.ps1')
    . (Join-Path $script:Folder 'Invoke-RemoveSensitivityLabelPolicyTemplate.ps1')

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

Describe 'Label policy templates' {
    BeforeEach {
        $script:Rows = @(
            [pscustomobject]@{ PartitionKey = 'SensitivityLabelPolicyTemplate'; RowKey = $script:First; JSON = '{"Name":"Zeta policy","Labels":[{"DisplayName":"Public"}]}' }
            [pscustomobject]@{ PartitionKey = 'SensitivityLabelPolicyTemplate'; RowKey = $script:Second; JSON = '{"Name":"Alpha policy","Labels":[{"DisplayName":"Internal","ParentDisplayName":"Confidential"}],"ExchangeLocation":["All"]}' }
            [pscustomobject]@{ PartitionKey = 'SensitivityLabelTemplate'; RowKey = 'aaaaaaaa-0000-4000-8000-000000000003'; JSON = '{"Name":"A label template"}' }
        )
        $script:Filters = [System.Collections.Generic.List[string]]::new()
        $script:Removed = [System.Collections.Generic.List[object]]::new()
        $script:Logs.Clear()
        $script:TableFails = $false
        $script:WriteAccess = $true
    }

    It '<Name> runs without a tenant' -ForEach @(
        @{ Name = 'ListSensitivityLabelPolicyTemplates' }
        @{ Name = 'RemoveSensitivityLabelPolicyTemplate' }
    ) {
        Get-Functionality $Name | Should -Be 'Entrypoint,AnyTenant'
    }

    Context 'list' {
        It 'lists only label policy templates, sorted by policy name, each with its GUID' {
            $Response = Invoke-Endpoint 'ListSensitivityLabelPolicyTemplates'
            $Response.StatusCode | Should -Be 200
            @($Response.Body.Name) | Should -Be @('Alpha policy', 'Zeta policy')
            @($Response.Body.GUID) | Should -Be @($script:Second, $script:First)
            $Response.Body[0].Labels[0].ParentDisplayName | Should -Be 'Confidential'
            $script:Filters | Should -Be @("PartitionKey eq 'SensitivityLabelPolicyTemplate'")
        }

        It 'returns only the template with the requested ID' {
            $Response = Invoke-Endpoint 'ListSensitivityLabelPolicyTemplates' @{ ID = $script:First }
            @($Response.Body).Count | Should -Be 1
            $Response.Body[0].Name | Should -Be 'Zeta policy'
        }

        It 'returns an empty list when nothing is saved' {
            $script:Rows = @()
            $Response = Invoke-Endpoint 'ListSensitivityLabelPolicyTemplates'
            $Response.StatusCode | Should -Be 200
            @($Response.Body).Count | Should -Be 0
        }

        It 'answers 500, not an empty list, when the table cannot be read' {
            $ErrorActionPreference = 'Continue'
            $script:TableFails = $true
            $Response = Invoke-Endpoint 'ListSensitivityLabelPolicyTemplates'
            $Response.StatusCode | Should -Be 500
            $Response.Body.Results | Should -BeLike 'Could not read the label policy templates:*'
        }
    }

    Context 'remove' {
        It 'deletes the template with the given ID and logs it globally' {
            $Response = Invoke-Endpoint 'RemoveSensitivityLabelPolicyTemplate' -Body @{ ID = $script:First }
            $Response.StatusCode | Should -Be 200
            $script:Removed.Count | Should -Be 1
            $script:Removed[0].RowKey | Should -Be $script:First
            $script:Removed[0].PartitionKey | Should -Be 'SensitivityLabelPolicyTemplate'
            @($script:Logs.Sev) | Should -Be @('Info')
            $script:Logs[0].tenant | Should -Be 'Global'
        }

        It 'answers 400 without a write for an ID that is not a GUID' {
            (Invoke-Endpoint 'RemoveSensitivityLabelPolicyTemplate' -Body @{ ID = "x' or PartitionKey ne '" }).StatusCode | Should -Be 400
            $script:Removed.Count | Should -Be 0
            @($script:Logs.Sev) | Should -Be @('Warning')
        }

        It 'answers 403 without a read or write for a role limited to specific tenants' {
            $script:WriteAccess = $false
            (Invoke-Endpoint 'RemoveSensitivityLabelPolicyTemplate' -Body @{ ID = $script:First }).StatusCode | Should -Be 403
            $script:Filters.Count | Should -Be 0
            $script:Removed.Count | Should -Be 0
        }

        It 'answers 404 for a template that does not exist, including one of another kind' {
            (Invoke-Endpoint 'RemoveSensitivityLabelPolicyTemplate' -Body @{ ID = 'aaaaaaaa-0000-4000-8000-000000000003' }).StatusCode | Should -Be 404
            $script:Removed.Count | Should -Be 0
            @($script:Logs.Sev) | Should -Be @('Warning')
        }

        It 'answers 500 without deleting and logs an error when the table cannot be read' {
            $ErrorActionPreference = 'Continue'
            $script:TableFails = $true
            $Response = Invoke-Endpoint 'RemoveSensitivityLabelPolicyTemplate' -Body @{ ID = $script:First }
            $Response.StatusCode | Should -Be 500
            $script:Removed.Count | Should -Be 0
            @($script:Logs.Sev) | Should -Be @('Error')
        }
    }
}
