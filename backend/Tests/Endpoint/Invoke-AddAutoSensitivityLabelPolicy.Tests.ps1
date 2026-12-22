# Pester tests for Invoke-AddAutoSensitivityLabelPolicy: checking an auto-labeling policy template and queuing its deploy, one task per tenant

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    Add-Type -Path (Join-Path $RepoRoot 'Shared/CIPPSharp/bin/CIPPSharp.dll') -ErrorAction SilentlyContinue
    $script:Fixture = Get-Content (Join-Path $RepoRoot 'Tests/Security/Fixtures/AutoLabelDeploy.json') -Raw | ConvertFrom-Json

    ([PSObject].Assembly.GetType('System.Management.Automation.TypeAccelerators')).GetMethod('Add').Invoke(
        $null, @('HttpStatusCode', [System.Net.HttpStatusCode]))
    class HttpResponseContext {
        [int]$StatusCode
        [object]$Body
    }

    $script:Logs = [System.Collections.Generic.List[object]]::new()
    $script:ExoCalls = [System.Collections.Generic.List[string]]::new()
    $script:Started = [System.Collections.Generic.List[object]]::new()
    $script:Queued = [System.Collections.Generic.List[object]]::new()
    $script:Updated = [System.Collections.Generic.List[object]]::new()
    function Write-LogMessage { param($headers, $API, $tenant, $message, $Sev, $LogData) $script:Logs.Add([pscustomobject]@{ Sev = $Sev; tenant = $tenant; message = $message; headers = $headers; LogData = $LogData }) }
    function Get-CippException { param($Exception) [pscustomobject]@{ NormalizedError = "$($Exception.Exception.Message)" } }
    function Test-CIPPAccess { param($Request, [switch]$TenantList) $script:AllowedIds }
    function Get-Tenants { param([switch]$IncludeErrors) $script:Tenants }
    function New-ExoRequest { [CmdletBinding()] param($tenantid, $cmdlet, $cmdParams, [switch]$Compliance) $script:ExoCalls.Add($cmdlet) }
    function New-CippQueueEntry { param($Name, $Link, $Reference, $TotalTasks) if ($script:QueueFails) { throw 'The queue table is unavailable.' }; $script:Queued.Add([pscustomobject]@{ Name = $Name; Link = $Link; TotalTasks = $TotalTasks }); @{ PartitionKey = 'CippQueue'; RowKey = 'queue-1' } }
    function Start-CIPPOrchestrator { [CmdletBinding()] param($InputObject) if ($script:StartFails) { throw 'The orchestrator did not start.' }; $script:Started.Add($InputObject) }
    function Update-CippQueueEntry { param($RowKey, $Status) if ($script:UpdateFails) { throw 'The queue table is unavailable.' }; $script:Updated.Add([pscustomobject]@{ RowKey = $RowKey; Status = $Status }) }
    foreach ($File in 'Compare-CIPPAutoSensitivityLabelPolicy', 'Get-CippErrorStatusCode') {
        . (Join-Path $RepoRoot "Modules/CIPPCore/Public/$File.ps1")
    }
    . (Join-Path $RepoRoot 'Modules/CIPPHTTP/Public/Entrypoints/HTTP Functions/Security/Compliance-SensitivityLabel/Invoke-AddAutoSensitivityLabelPolicy.ps1')

    $script:Contoso = [pscustomobject]@{ defaultDomainName = 'contoso.onmicrosoft.com'; customerId = '11111111-1111-1111-1111-111111111111' }
    $script:Fabrikam = [pscustomobject]@{ defaultDomainName = 'fabrikam.onmicrosoft.com'; customerId = '22222222-2222-2222-2222-222222222222' }
    $script:Interactive = @{ 'x-ms-client-principal' = [System.Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes((@{ userDetails = 'tech@msp.example'; userRoles = @('editor') } | ConvertTo-Json -Compress))); 'x-ms-client-principal-idp' = 'azureStaticWebApps'; 'x-forwarded-for' = '198.51.100.20:51234, 10.0.0.4'; authorization = 'Bearer secret' }

    function Copy-Object($Value) { $Value | ConvertTo-Json -Depth 50 | ConvertFrom-Json }
    function Get-NewTemplate {
        $Template = Copy-Object $script:Fixture.Templates.Regulated
        $Template.Name = 'Brand new'
        $Template.ApplySensitivityLabel = [pscustomobject]@{ DisplayName = '%RestrictedLabel%' }
        foreach ($Rule in $Template.Rules) { $Rule.Name = "$($Rule.Name) new" }
        $Template | ConvertTo-Json -Depth 50 -Compress
    }
    function Invoke-Deploy($Tenants, $Json, $Headers = $script:Interactive) {
        Invoke-AddAutoSensitivityLabelPolicy -Request ([pscustomobject]@{
                Params  = @{ CIPPEndpoint = 'AddAutoSensitivityLabelPolicy' }
                Headers = $Headers
                Query   = [pscustomobject]@{}
                Body    = [pscustomobject]@{
                    PowerShellCommand = $Json
                    selectedTenants   = @(foreach ($Tenant in $Tenants) { [pscustomobject]@{ label = $Tenant; value = $Tenant } })
                }
            }) -TriggerMetadata $null
    }
}

Describe 'Invoke-AddAutoSensitivityLabelPolicy' {
    BeforeEach {
        $script:Tenants = @($script:Contoso, $script:Fabrikam)
        $script:AllowedIds = @('AllTenants')
        $script:QueueFails = $false
        $script:StartFails = $false
        $script:UpdateFails = $false
        $script:Logs.Clear()
        $script:ExoCalls.Clear()
        $script:Started.Clear()
        $script:Queued.Clear()
        $script:Updated.Clear()
    }

    Context 'refused requests' {
        It 'answers 400 and queues nothing when <Case>' -ForEach @(
            @{ Case = 'there is no template'; Json = ''; Tenants = @('contoso.onmicrosoft.com'); Message = 'PowerShellCommand must be the auto-labeling policy template as JSON.' }
            @{ Case = 'the template is not JSON'; Json = '{"Name":'; Tenants = @('contoso.onmicrosoft.com'); Message = 'PowerShellCommand is not valid JSON.' }
            @{ Case = 'the template is JSON but not an object'; Json = '[1]'; Tenants = @('contoso.onmicrosoft.com'); Message = 'PowerShellCommand is not valid JSON.' }
            @{ Case = 'the template holds a mode'; Json = '{"Name":"P","Mode":"Enable","ApplySensitivityLabel":{"DisplayName":"A"}}'; Tenants = @('contoso.onmicrosoft.com'); Message = "Nothing was written: the template holds 'Mode'.*" }
            @{ Case = 'the template cannot be deployed'; Json = '{"Name":"P","ApplySensitivityLabel":{"DisplayName":"A"},"SharePointLocation":["https://contoso.sharepoint.com"]}'; Tenants = @('contoso.onmicrosoft.com'); Message = 'Nothing was written: SharePointLocation must be*' }
            @{ Case = 'no tenant is selected'; Json = '{"Name":"P","ApplySensitivityLabel":{"DisplayName":"A"}}'; Tenants = @(); Message = 'Select at least one tenant.' }
            @{ Case = 'All Tenants is selected'; Json = '{"Name":"P","ApplySensitivityLabel":{"DisplayName":"A"}}'; Tenants = @('contoso.onmicrosoft.com', 'AllTenants'); Message = 'All Tenants cannot be used*' }
        ) {
            $Response = Invoke-Deploy $Tenants $Json
            $Response.StatusCode | Should -Be 400
            $Response.Body.Results | Should -BeLike $Message
            $script:Queued.Count | Should -Be 0
            $script:Started.Count | Should -Be 0
            $script:ExoCalls.Count | Should -Be 0
            @($script:Logs.Sev) | Should -Be @('Warning')
            $script:Logs[0].tenant | Should -Be 'Global'
        }

        It 'answers 403 and queues nothing when no selected tenant is one the role reaches, naming them' {
            $script:AllowedIds = @('33333333-3333-3333-3333-333333333333')
            $Response = Invoke-Deploy @('contoso.onmicrosoft.com', 'unknown.onmicrosoft.com') (Get-NewTemplate)
            $Response.StatusCode | Should -Be 403
            $Response.Body.Results | Should -Be 'Nothing was queued: your role cannot deploy to contoso.onmicrosoft.com, unknown.onmicrosoft.com. Take those tenants out of the selection.'
            $script:Queued.Count | Should -Be 0
            $script:Started.Count | Should -Be 0
        }

        It 'answers 403 and queues nothing, not even the reachable tenant, when one selected tenant is outside the role' {
            $script:AllowedIds = @($script:Fabrikam.customerId)
            $Response = Invoke-Deploy @('contoso.onmicrosoft.com', 'fabrikam.onmicrosoft.com') (Get-NewTemplate)
            $Response.StatusCode | Should -Be 403
            $Response.Body.Results | Should -Be 'Nothing was queued: your role cannot deploy to contoso.onmicrosoft.com. Take those tenants out of the selection.'
            $script:Queued.Count | Should -Be 0
            $script:Started.Count | Should -Be 0
            @($script:Logs.Sev) | Should -Be @('Warning')
        }
    }

    Context 'queuing' {
        It 'answers 202 with the queue id and queues one task for the tenant, calling nothing at Microsoft during the request' {
            $Response = Invoke-Deploy @('contoso.onmicrosoft.com') (Get-NewTemplate)
            $Response.StatusCode | Should -Be 202
            $Response.Body.Metadata.QueueId | Should -Be 'queue-1'
            $Response.Body.Results | Should -Be "Queued auto-labeling policy 'Brand new' for 1 tenant. Each tenant's result is in the queue and the logbook."
            $script:ExoCalls.Count | Should -Be 0
            $script:Started.Count | Should -Be 1
            @($script:Started[0].Batch).Count | Should -Be 1
            $script:Started[0].OrchestratorName | Should -Be 'AutoSensitivityLabelPolicyOrchestrator'
            $script:Started[0].SkipLog | Should -BeTrue
        }

        It 'logs the accepted request as information with the technician, the policy, the queue id and the tenant count' {
            $null = Invoke-Deploy @('contoso.onmicrosoft.com', 'fabrikam.onmicrosoft.com') (Get-NewTemplate)
            @($script:Logs.Sev) | Should -Be @('Info')
            $script:Logs[0].message | Should -Be "Queued auto-labeling policy 'Brand new' for 2 tenants (queue queue-1)"
            $script:Logs[0].headers['x-ms-client-principal'] | Should -Be $script:Interactive['x-ms-client-principal']
            $script:Logs[0].LogData.QueueId | Should -Be 'queue-1'
            $script:Logs[0].LogData.Policy | Should -Be 'Brand new'
            $script:Logs[0].LogData.TenantCount | Should -Be 2
        }

        It 'logs no acceptance when the request is not accepted' {
            $script:StartFails = $true
            $null = Invoke-Deploy @('contoso.onmicrosoft.com') (Get-NewTemplate)
            @($script:Logs.Where({ $_.Sev -eq 'Info' })).Count | Should -Be 0
        }

        It 'names the queue entry and gives it one task per tenant' {
            $null = Invoke-Deploy @('contoso.onmicrosoft.com', 'fabrikam.onmicrosoft.com') (Get-NewTemplate)
            $script:Queued[0].Name | Should -Be 'Deploy auto-labeling policy - Brand new'
            $script:Queued[0].Link | Should -Be '/security/compliance/auto-label-policies'
            $script:Queued[0].TotalTasks | Should -Be 2
        }

        It 'queues one task per tenant, carrying the tenant, the template and the queue id, and the tenant''s current domain for a tenant given by id' {
            $Json = Get-NewTemplate
            $Response = Invoke-Deploy @('contoso.onmicrosoft.com', $script:Fabrikam.customerId) $Json
            $Response.Body.Results | Should -BeLike "Queued auto-labeling policy 'Brand new' for 2 tenants.*"
            $Batch = @($script:Started[0].Batch)
            @($Batch.Tenant) | Should -Be @('contoso.onmicrosoft.com', 'fabrikam.onmicrosoft.com')
            @($Batch.TenantId) | Should -Be @($script:Contoso.customerId, $script:Fabrikam.customerId)
            @($Batch.QueueId | Select-Object -Unique) | Should -Be @('queue-1')
            @($Batch.FunctionName | Select-Object -Unique) | Should -Be @('ExecAddAutoSensitivityLabelPolicy')
            $Batch[0].TemplateJson | Should -BeExactly $Json
        }

        It 'queues a tenant once however many ways it is selected' {
            $null = Invoke-Deploy @('contoso.onmicrosoft.com', 'CONTOSO.onmicrosoft.com', $script:Contoso.customerId) (Get-NewTemplate)
            @($script:Started[0].Batch).Count | Should -Be 1
            $script:Queued[0].TotalTasks | Should -Be 1
        }

        It 'carries the technician for the logbook, and not the request''s other headers' {
            $null = Invoke-Deploy @('contoso.onmicrosoft.com') (Get-NewTemplate)
            $Audit = @($script:Started[0].Batch)[0].AuditHeaders
            ([System.Text.Encoding]::UTF8.GetString([System.Convert]::FromBase64String($Audit['x-ms-client-principal'])) | ConvertFrom-Json).userDetails | Should -Be 'tech@msp.example'
            $Audit['x-forwarded-for'] | Should -Be '198.51.100.20:51234'
            $Audit.ContainsKey('authorization') | Should -BeFalse
        }

        It 'carries an API client by its name and id' {
            $Headers = @{ 'x-ms-client-principal-idp' = 'aad'; 'x-ms-client-principal-name' = '6b1f9a52-0000-4000-8000-00000000c1a0'; 'x-ms-client-principal' = $script:Interactive['x-ms-client-principal'] }
            $null = Invoke-Deploy @('contoso.onmicrosoft.com') (Get-NewTemplate) $Headers
            $Audit = @($script:Started[0].Batch)[0].AuditHeaders
            $Audit['x-ms-client-principal-idp'] | Should -Be 'aad'
            $Audit['x-ms-client-principal-name'] | Should -Be '6b1f9a52-0000-4000-8000-00000000c1a0'
            $Audit.ContainsKey('x-ms-client-principal') | Should -BeFalse
        }
    }

    Context 'a queue that cannot be made or started' {
        It 'answers 500 and starts nothing when the queue entry cannot be made, and logs an error' {
            $script:QueueFails = $true
            $Response = Invoke-Deploy @('contoso.onmicrosoft.com') (Get-NewTemplate)
            $Response.StatusCode | Should -Be 500
            $Response.Body.Results | Should -Be 'Nothing was deployed: CIPP could not create the queue. The queue table is unavailable.'
            $script:Started.Count | Should -Be 0
            @($script:Logs.Sev) | Should -Be @('Error')
            @($script:Logs.tenant) | Should -Be @('Global')
        }

        It 'answers 500, marks the queue failed and logs an error when the orchestrator does not start' {
            $script:StartFails = $true
            $Response = Invoke-Deploy @('contoso.onmicrosoft.com') (Get-NewTemplate)
            $Response.StatusCode | Should -Be 500
            $Response.Body.Results | Should -BeLike 'CIPP could not confirm that it started the deploy for queue queue-1. The orchestrator did not start. Check the queue and the logbook before you try again.'
            $script:Updated | Should -HaveCount 1
            $script:Updated[0].Status | Should -Be 'Failed'
            @($script:Logs.Sev) | Should -Be @('Error')
            @($script:Logs.tenant) | Should -Be @('Global')
        }

        It 'still answers 500 and logs a warning when the queue cannot be marked failed' {
            $script:StartFails = $true
            $script:UpdateFails = $true
            $Response = Invoke-Deploy @('contoso.onmicrosoft.com') (Get-NewTemplate)
            $Response.StatusCode | Should -Be 500
            @($script:Logs.Sev) | Should -Be @('Warning', 'Error')
            @($script:Logs.tenant) | Should -Be @('Global', 'Global')
        }
    }
}
