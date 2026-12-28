BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    Add-Type -Path (Join-Path $RepoRoot 'Shared/CIPPSharp/bin/CIPPSharp.dll')

    class HttpResponseContext {
        [int]$StatusCode
        [object]$Body
    }

    function Get-CippTable { param($tablename) @{ TableName = $tablename } }
    function Get-CIPPAzDataTableEntity { param($TableName, $Filter) }
    function Add-CIPPAzDataTableEntity { param($TableName, $Entity, [switch]$Force) }
    function Remove-CIPPAzDataTableEntity { param($TableName, $Entity, [switch]$Force) }
    function Write-LogMessage { param($headers, $API, $tenant, $message, $Sev, $LogData) }
    function Get-CippException { param($Exception) [pscustomobject]@{ NormalizedError = $Exception.Exception.Message } }
    function Test-CippTemplateWriteAccess { $true }
    foreach ($Helper in 'Get-CippErrorStatusCode.ps1', 'ConvertTo-CIPPODataFilterValue.ps1', 'Resolve-CIPPDefenderIndicatorInput.ps1') {
        . (Get-ChildItem -Path (Join-Path $RepoRoot 'Modules') -Recurse -Filter $Helper -File | Select-Object -First 1 -ExpandProperty FullName)
    }

    $script:Root = Join-Path $RepoRoot 'Modules/CIPPHTTP/Public/Entrypoints/HTTP Functions/Security/Defender'
    foreach ($Name in 'Add', 'Edit', 'Remove') {
        . ([ScriptBlock]::Create("using namespace System.Net`n" + (Get-Content -LiteralPath (Join-Path $script:Root "Invoke-$($Name)DefenderIndicatorTemplate.ps1") -Raw)))
    }
    . ([ScriptBlock]::Create("using namespace System.Net`n" + (Get-Content -LiteralPath (Join-Path $script:Root 'Invoke-ListDefenderIndicatorTemplates.ps1') -Raw)))

    $script:TemplateId = '11111111-2222-3333-4444-555555555555'
    $script:Sha256 = 'a3f5' * 16

    function New-Body([hashtable]$Extra = @{}) {
        $Body = @{ templateName = 'Known bad'; IndicatorType = 'DomainName'; Values = @('Bad.example', 'bad.example', 'worse.example'); Action = 'Block'; Title = ' Bad site ' }
        foreach ($Key in $Extra.Keys) { $Body[$Key] = $Extra[$Key] }
        $Body
    }
    function Invoke-Template($Name, $Body, $Query = @{}) {
        & $Name -Request ([pscustomobject]@{ Params = @{ CIPPEndpoint = $Name -replace '^Invoke-' }; Headers = @{}; Query = [pscustomobject]$Query; Body = [pscustomobject]$Body })
    }
    function Get-Saved { $script:Saved.JSON | ConvertFrom-Json }
}

Describe 'Defender indicator template endpoints' {
    BeforeEach {
        $script:Saved = $null
        $script:Stored = [pscustomobject]@{ PartitionKey = 'DefenderIndicatorTemplate'; RowKey = $script:TemplateId; JSON = '{"templateName":"Known bad","indicatorType":"DomainName","action":"Block","values":["bad.example"],"title":"Bad site","description":"","severity":null}' }
        Mock Write-LogMessage {}
        Mock Add-CIPPAzDataTableEntity { $script:Saved = $Entity }
        Mock Remove-CIPPAzDataTableEntity {}
        Mock Get-CIPPAzDataTableEntity { $script:Stored }
    }

    It 'saves lowercased, unique values and writes nothing to a tenant' {
        $Response = Invoke-Template 'Invoke-AddDefenderIndicatorTemplate' (New-Body @{ Description = ' Ticket 1 '; Severity = 'High' })
        $Response.StatusCode | Should -Be 200
        $script:Saved.PartitionKey | Should -BeExactly 'DefenderIndicatorTemplate'
        $Template = Get-Saved
        @($Template.values) | Should -Be @('bad.example', 'worse.example')
        $Template.indicatorType | Should -BeExactly 'DomainName'
        $Template.title | Should -BeExactly 'Bad site'
        $Template.description | Should -BeExactly 'Ticket 1'
        $Template.severity | Should -BeExactly 'High'
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $Sev -eq 'Info' -and $message -like "*'Known bad' with 2 Block DomainName values*" }
    }

    It 'refuses <Case> with 400 and logs a warning' -ForEach @(
        @{ Case = 'no name'; Extra = @{ templateName = ' ' } }
        @{ Case = 'no values'; Extra = @{ Values = @() } }
        @{ Case = 'an invalid value'; Extra = @{ Values = @('http://bad.example') } }
        @{ Case = 'an action the type does not take'; Extra = @{ Action = 'BlockAndRemediate' } }
        @{ Case = 'Allow without the acknowledgement'; Extra = @{ Action = 'Allowed' } }
    ) {
        $Response = Invoke-Template 'Invoke-AddDefenderIndicatorTemplate' (New-Body $Extra)
        $Response.StatusCode | Should -Be 400
        Should -Invoke Add-CIPPAzDataTableEntity -Times 0 -Exactly
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $Sev -eq 'Warning' }
    }

    It 'returns 500 and logs an error when the template cannot be stored' {
        Mock Add-CIPPAzDataTableEntity { throw 'Table unavailable' }
        $Response = Invoke-Template 'Invoke-AddDefenderIndicatorTemplate' (New-Body)
        $Response.StatusCode | Should -Be 500
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $Sev -eq 'Error' }
    }

    It 'accepts Allow once it is acknowledged, on create and on every edit' {
        (Invoke-Template 'Invoke-AddDefenderIndicatorTemplate' (New-Body @{ Action = 'Allowed'; acknowledgeAllow = $true })).StatusCode | Should -Be 200
        $Edit = New-Body @{ GUID = $script:TemplateId; Action = 'Allowed' }
        (Invoke-Template 'Invoke-EditDefenderIndicatorTemplate' $Edit).StatusCode | Should -Be 400
        $Edit.acknowledgeAllow = $true
        (Invoke-Template 'Invoke-EditDefenderIndicatorTemplate' $Edit).StatusCode | Should -Be 200
        (Get-Saved).action | Should -BeExactly 'Allowed'
    }

    It 'edits the same row, and an empty list of values is allowed' {
        $Response = Invoke-Template 'Invoke-EditDefenderIndicatorTemplate' (New-Body @{ GUID = $script:TemplateId; Values = @(); Action = 'Warn' })
        $Response.StatusCode | Should -Be 200
        $script:Saved.RowKey | Should -BeExactly $script:TemplateId
        $script:Saved.JSON | Should -BeLike '*"values":`[`]*'
        (Get-Saved).action | Should -BeExactly 'Warn'
    }

    It 'refuses <Case> on edit and keeps the stored template' -ForEach @(
        @{ Case = 'another indicator type'; Extra = @{ IndicatorType = 'Url'; Values = @('https://bad.example') }; Status = 400; Message = '*cannot be changed*' }
        @{ Case = 'a request without Values'; Extra = @{ Values = $null }; Status = 400; Message = '*Values is required*' }
        @{ Case = 'no GUID'; Extra = @{ GUID = $null }; Status = 400; Message = '*GUID is required*' }
        @{ Case = 'a GUID that is not one'; Extra = @{ GUID = "x' or 1" }; Status = 400; Message = '*not a valid template ID*' }
    ) {
        $Body = New-Body @{ GUID = $script:TemplateId }
        foreach ($Key in $Extra.Keys) { $Body[$Key] = $Extra[$Key] }
        $Response = Invoke-Template 'Invoke-EditDefenderIndicatorTemplate' $Body
        $Response.StatusCode | Should -Be $Status
        $Response.Body.Results | Should -BeLike $Message
        Should -Invoke Add-CIPPAzDataTableEntity -Times 0 -Exactly
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $Sev -eq 'Warning' }
    }

    It 'returns 404 for a template that does not exist (<Name>)' -ForEach @(
        @{ Name = 'Invoke-EditDefenderIndicatorTemplate' }
        @{ Name = 'Invoke-RemoveDefenderIndicatorTemplate' }
    ) {
        $script:Stored = $null
        (Invoke-Template $Name (New-Body @{ GUID = $script:TemplateId; ID = $script:TemplateId })).StatusCode | Should -Be 404
        Should -Invoke Add-CIPPAzDataTableEntity -Times 0 -Exactly
        Should -Invoke Remove-CIPPAzDataTableEntity -Times 0 -Exactly
    }

    It 'deletes a template and says its indicators stay' {
        $Response = Invoke-Template 'Invoke-RemoveDefenderIndicatorTemplate' @{ ID = $script:TemplateId }
        $Response.StatusCode | Should -Be 200
        $Response.Body.Results | Should -BeLike "Deleted Defender indicator template 'Known bad'. Indicators it already created stay in the tenants."
        Should -Invoke Remove-CIPPAzDataTableEntity -Times 1 -Exactly
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $Sev -eq 'Info' }
    }

    It 'lists each template with its values and a picker label naming type and action' {
        $Response = Invoke-Template 'Invoke-ListDefenderIndicatorTemplates' @{}
        $Response.StatusCode | Should -Be 200
        $Row = @($Response.Body)[0]
        $Row.GUID | Should -BeExactly $script:TemplateId
        $Row.valueCount | Should -Be 1
        @($Row.values) | Should -Be @('bad.example')
        $Row.pickerLabel | Should -BeExactly 'Known bad (Domain, Block)'
    }

    It 'returns 500, not an empty list, when the templates cannot be read' {
        Mock Get-CIPPAzDataTableEntity { throw 'Table unavailable' }
        $Response = Invoke-Template 'Invoke-ListDefenderIndicatorTemplates' @{}
        $Response.StatusCode | Should -Be 500
        $Response.Body.Results | Should -BeLike 'Failed to list*'
    }
}
