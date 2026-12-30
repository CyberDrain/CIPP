# A task run now acts for whoever started it, for that run only: the caller's headers go in RunNowHeaders, which the
# orchestrator hands to that run and clears, while the task's stored parameters keep the creator's headers for later runs.

BeforeAll {
    . (Join-Path $PSScriptRoot '../../Modules/CIPPCore/Public/ConvertTo-CIPPODataFilterValue.ps1')
    function Get-CippRequestAllowedPermissions { }
    function Get-CIPPTable { param($TableName) }
    function Get-CIPPAzDataTableEntity { param($Context, $Filter, $First) }
    function Add-CIPPAzDataTableEntity { param($Context, $Entity, [switch]$Force) }
    function Add-CippQueueMessage { param($Cmdlet, $Parameters) }
    function Get-CIPPScheduledTaskNextRun { param($Recurrence, $ScheduledTime, [switch]$Due) 0 }
    function Get-NormalizedError { param($Message) $Message }
    function Write-LogMessage { param($headers, $API, $message, $Sev, $Tenant) }
    . (Join-Path $PSScriptRoot '../../Modules/CIPPCore/Public/Add-CIPPScheduledTask.ps1')

    $script:Runner = @{ 'x-ms-client-principal' = 'runner-principal'; 'x-ms-client-principal-name' = 'runner@msp.example'; 'x-forwarded-for' = '10.0.0.1' }
    $script:StoredParameters = '{"TenantFilter":"contoso.com","Headers":{"x-ms-client-principal":"creator-principal","x-ms-client-principal-name":"admin@msp.example"}}'
}

Describe 'Add-CIPPScheduledTask run now' {
    BeforeEach {
        $script:Saved = $null
        Mock Add-CIPPAzDataTableEntity { $script:Saved = $Entity }
        Mock Add-CippQueueMessage { }
        Mock Write-LogMessage { }
        Mock Get-CIPPAzDataTableEntity {
            [pscustomobject]@{ PartitionKey = 'ScheduledTask'; RowKey = 'task-1'; Name = 'JIT'; Tenant = 'contoso.com'; Recurrence = '1d'; ScheduledTime = '0'; TaskState = 'Planned'; Parameters = $script:StoredParameters }
        }
    }

    It 'records the caller''s headers for this run' {
        $null = Add-CIPPScheduledTask -RowKey 'task-1' -RunNow -Headers $script:Runner

        $RunNow = $script:Saved.RunNowHeaders | ConvertFrom-Json
        $RunNow.'x-ms-client-principal' | Should -Be 'runner-principal'
        $RunNow.'x-ms-client-principal-name' | Should -Be 'runner@msp.example'
    }

    It 'logs the current domain of a task stored by customerId' {
        function Get-Tenants { param($TenantFilter) [pscustomobject]@{ customerId = $TenantFilter; defaultDomainName = 'contoso.com' } }
        Mock Get-CIPPAzDataTableEntity { [pscustomobject]@{ PartitionKey = 'ScheduledTask'; RowKey = 'task-1'; Name = 'Backup'; Tenant = '11111111-1111-1111-1111-111111111111'; Recurrence = '1d'; ScheduledTime = '0'; TaskState = 'Planned' } }
        $null = Add-CIPPScheduledTask -RowKey 'task-1' -RunNow -Headers $script:Runner

        $script:Saved.Tenant | Should -Be '11111111-1111-1111-1111-111111111111'
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $message -like '*scheduled to run now' -and $Tenant -eq 'contoso.com' }
    }

    It 'leaves the creator''s stored headers in place for later runs' {
        $null = Add-CIPPScheduledTask -RowKey 'task-1' -RunNow -Headers $script:Runner

        $script:Saved.Parameters | Should -Be $script:StoredParameters
    }
}
