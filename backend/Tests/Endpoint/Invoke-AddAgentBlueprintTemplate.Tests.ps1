BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    Add-Type -Path (Join-Path $RepoRoot 'Shared/CIPPSharp/bin/CIPPSharp.dll') -ErrorAction SilentlyContinue
    class HttpResponseContext { [object]$StatusCode; [object]$Body }
    $Accelerators = [psobject].Assembly.GetType('System.Management.Automation.TypeAccelerators')
    if (-not $Accelerators::Get.ContainsKey('HttpStatusCode')) { $Accelerators::Add('HttpStatusCode', [System.Net.HttpStatusCode]) }

    function Test-CippTemplateWriteAccess { param($PartitionKey, $RowKey) $true }
    function Get-CippTable { param($tablename) @{ TableName = $tablename } }
    function Get-CIPPAzDataTableEntity { param($TableName, $Filter) }
    function Add-CIPPAzDataTableEntity { param($TableName, $Entity, [switch]$Force) }
    function Write-LogMessage { param($headers, $API, $tenant, $message, $Sev, $LogData) }
    function Get-CippException { param($Exception) @{ NormalizedError = $Exception.Exception.Message } }
    . (Get-ChildItem (Join-Path $RepoRoot 'Modules/CIPPCore') -Recurse -Filter 'Get-CippErrorStatusCode.ps1').FullName
    . (Join-Path $RepoRoot 'Modules/CIPPHTTP/Public/Entrypoints/HTTP Functions/Tenant/AI/Invoke-AddAgentBlueprintTemplate.ps1')

    $Graph = '00000003-0000-0000-c000-000000000000'
    $Role = '97235f07-e226-4f63-ace3-39588e11d3a1'
    $Existing = '11111111-1111-1111-1111-111111111111'
    function Invoke-Add($Body) { Invoke-AddAgentBlueprintTemplate -Request ([pscustomobject]@{ Body = [pscustomobject]$Body; Params = @{ CIPPEndpoint = 'AddAgentBlueprintTemplate' }; Headers = @{} }) }
}

Describe 'Invoke-AddAgentBlueprintTemplate' {
    BeforeEach {
        $script:Saved = $null
        Mock Add-CIPPAzDataTableEntity { $script:Saved = $Entity.JSON | ConvertFrom-Json }
        Mock Get-CIPPAzDataTableEntity { [pscustomobject]@{ RowKey = $Existing; JSON = '{"displayName":"Support"}' } }
        $Body = @{ displayName = 'Helpdesk'; sponsors = @('admin@contoso.com'); permissions = [pscustomobject]@{ $Graph = [pscustomobject]@{ applicationPermissions = @([pscustomobject]@{ id = $Role; value = 'User.Read.All'; junk = 'x' }); delegatedPermissions = @() } } }
    }

    It 'stores only the fields it knows' {
        (Invoke-Add $Body).StatusCode | Should -Be ([System.Net.HttpStatusCode]::OK)
        $script:Saved.PSObject.Properties.Name | Should -Be @('displayName', 'description', 'sponsors', 'permissions')
        $script:Saved.permissions.$Graph.applicationPermissions[0].PSObject.Properties.Name | Should -Be @('id', 'value')
    }

    It 'saves an existing template under its own name' {
        $Body.displayName = 'support'
        $Body.TemplateGUID = $Existing
        (Invoke-Add $Body).StatusCode | Should -Be ([System.Net.HttpStatusCode]::OK)
    }

    It 'refuses <Case>' -ForEach @(
        @{ Case = 'a second template with the same name'; Change = @{ displayName = 'SUPPORT' }; Reason = 'already exists' }
        @{ Case = 'renaming a template'; Change = @{ TemplateGUID = '11111111-1111-1111-1111-111111111111' }; Reason = 'cannot be renamed' }
        @{ Case = 'an API that is not a GUID'; Change = @{ permissions = '{"graph":{"applicationPermissions":[]}}' | ConvertFrom-Json }; Reason = 'not valid' }
        @{ Case = 'a role id that is not a GUID'; Change = @{ permissions = '{"00000003-0000-0000-c000-000000000000":{"applicationPermissions":[{"id":"x","value":"y"}]}}' | ConvertFrom-Json }; Reason = 'not valid' }
        @{ Case = 'two scopes in one name'; Change = @{ permissions = '{"00000003-0000-0000-c000-000000000000":{"delegatedPermissions":[{"id":"x","value":"User.Read Mail.Send"}]}}' | ConvertFrom-Json }; Reason = 'not valid' }
    ) {
        foreach ($Key in $Change.Keys) { $Body[$Key] = $Change[$Key] }
        $Response = Invoke-Add $Body
        $Response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::BadRequest)
        $Response.Body.Results | Should -Match $Reason
        $script:Saved | Should -BeNullOrEmpty
    }
}
