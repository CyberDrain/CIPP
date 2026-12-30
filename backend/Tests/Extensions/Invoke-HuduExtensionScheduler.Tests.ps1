BeforeAll {
    . "$PSScriptRoot/../../Modules/CippExtensions/Public/Hudu/Invoke-HuduExtensionScheduler.ps1"
    . "$PSScriptRoot/../../Modules/CippExtensions/Public/Extension Functions/Push-CippExtensionData.ps1"

    function Get-CIPPTable { param($TableName) @{ TableName = $TableName } }
    function Get-CIPPAzDataTableEntity { param($TableName, $Filter) }
    function Add-CIPPAzDataTableEntity { param($TableName, $Entity, [switch]$Force) }
    function Register-CIPPExtensionScheduledTasks { param([switch]$Reschedule, $NextSync, $Extensions) }
    function Get-Tenants { param([switch]$IncludeErrors) }
    function Start-CIPPOrchestrator { param($InputObject) }
    function Write-LogMessage { param($headers, $API, $tenant, $message, $Sev) }
    function Invoke-HuduExtensionSync { param($TenantFilter) }
}

Describe 'Invoke-HuduExtensionScheduler' {
    BeforeEach {
        $script:NextSync = $null
        Mock Get-CIPPAzDataTableEntity {
            switch ($TableName) {
                'Config' { if ($script:NextSync) { [pscustomobject]@{ NextSync = $script:NextSync } } }
                'CippMapping' {
                    [pscustomobject]@{ RowKey = 't1'; IntegrationId = '10' }
                    [pscustomobject]@{ RowKey = 't2'; IntegrationId = '' }
                    [pscustomobject]@{ RowKey = 'gone'; IntegrationId = '12' }
                }
            }
        }
        Mock Get-Tenants {
            [pscustomobject]@{ customerId = 't1'; defaultDomainName = 'a.onmicrosoft.com' }
            [pscustomobject]@{ customerId = 't2'; defaultDomainName = 'b.onmicrosoft.com' }
        }
        Mock Add-CIPPAzDataTableEntity { }
        Mock Register-CIPPExtensionScheduledTasks { }
        Mock Start-CIPPOrchestrator { 'instance-1' }
        Mock Write-LogMessage { }
    }

    It 'queues one sync per mapped tenant, four at a time, and moves the next run a day on' {
        $Result = Invoke-HuduExtensionScheduler

        $Result | Should -Be 'Hudu synchronization queued for 1 tenants'
        Should -Invoke Start-CIPPOrchestrator -Times 1 -Exactly -ParameterFilter {
            $InputObject.MaxConcurrency -eq 4 -and $InputObject.AllowCollision -eq $false -and $InputObject.Batch.Count -eq 1 -and
            $InputObject.Batch[0].FunctionName -eq 'CippExtensionData' -and $InputObject.Batch[0].TenantFilter -eq 'a.onmicrosoft.com' -and $InputObject.Batch[0].Extension -eq 'Hudu'
        }
        Should -Invoke Register-CIPPExtensionScheduledTasks -Times 1 -Exactly -ParameterFilter { $Extensions -eq 'Hudu' -and -not $Reschedule }
        $Expected = [DateTimeOffset]::UtcNow.AddHours(23).ToUnixTimeSeconds()
        Should -Invoke Add-CIPPAzDataTableEntity -Times 1 -Exactly -ParameterFilter {
            $TableName -eq 'Config' -and $Entity.PartitionKey -eq 'HuduSync' -and [Math]::Abs($Entity.NextSync - $Expected) -lt 60
        }
    }

    It 'waits until the stored next sync time has passed' {
        $script:NextSync = [DateTimeOffset]::UtcNow.AddHours(2).ToUnixTimeSeconds()

        Invoke-HuduExtensionScheduler | Should -BeNullOrEmpty

        Should -Invoke Start-CIPPOrchestrator -Times 0 -Exactly
        Should -Invoke Register-CIPPExtensionScheduledTasks -Times 0 -Exactly
    }

    It 'runs straight away with -Force' {
        $script:NextSync = [DateTimeOffset]::UtcNow.AddHours(2).ToUnixTimeSeconds()

        $null = Invoke-HuduExtensionScheduler -Force

        Should -Invoke Start-CIPPOrchestrator -Times 1 -Exactly
    }

    It 'reports a run skipped while the previous one is still going' {
        Mock Start-CIPPOrchestrator { 'Craft-HuduOrchestrator-Skipped' }

        Invoke-HuduExtensionScheduler | Should -Be 'Hudu synchronization skipped (a Hudu sync is still running) for 1 tenants'
    }
}

Describe 'Push-CippExtensionData batch item' {
    It 'syncs the tenant named by the fan-out item' {
        Mock Get-CIPPAzDataTableEntity { [pscustomobject]@{ config = '{"Hudu":{"Enabled":true}}' } }
        Mock Invoke-HuduExtensionSync { }

        Push-CippExtensionData -Item ([pscustomobject]@{ FunctionName = 'CippExtensionData'; TenantFilter = 'a.onmicrosoft.com'; Extension = 'Hudu' }) -InformationAction SilentlyContinue

        Should -Invoke Invoke-HuduExtensionSync -Times 1 -Exactly -ParameterFilter { $TenantFilter -eq 'a.onmicrosoft.com' }
    }
}
