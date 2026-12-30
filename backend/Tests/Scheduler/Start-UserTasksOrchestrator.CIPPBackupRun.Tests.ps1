# The CIPP configuration backup, saved by older versions with Tenant 'AllTenants', ran its identical backup for every
# managed tenant. The orchestrator now runs a CIPP backup once as the partner tenant and rewrites its row.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $FunctionPath = Get-ChildItem -Path (Join-Path $RepoRoot 'Modules') -Recurse -Filter 'Start-UserTasksOrchestrator.ps1' -File | Select-Object -First 1 -ExpandProperty FullName
    $script:BackupPath = Join-Path $RepoRoot 'Modules/CIPPCore/Public/New-CIPPBackup.ps1'

    function Get-CippTable { param($tablename) }
    function Get-CIPPAzDataTableEntity { param($Context, $Filter, $Property) }
    function Update-AzDataTableEntity { param($Context, $Entity, [switch]$Force) }
    function Get-Tenants { param($TenantFilter, [switch]$IncludeErrors) }
    function Get-CIPPSchedulerBlockedCommands { @() }
    function Expand-CIPPTenantGroups { param($TenantFilter) }
    function New-CippQueueEntry { param($Name, $Reference, $TotalTasks) }
    function Start-CIPPOrchestrator { param($InputObject) }
    function Get-CIPPScheduledTaskNextRun { param($Recurrence, $ScheduledTime) }
    function Write-LogMessage { param($headers, $API, $message, $Sev, $tenant, $tenantid, $LogData) }
    function Get-CIPPAlertFixture { param($TenantFilter, $Threshold) }
    function Invoke-TenantlessFixture { param($Value) }

    . $FunctionPath
    # The orchestrator resolves the command, it never runs it.
    . $script:BackupPath

    function New-TaskRow {
        param([hashtable]$Overrides = @{})
        $Row = @{
            PartitionKey  = 'ScheduledTask'
            RowKey        = 'task-1'
            Name          = 'Automated CIPP Backup'
            Command       = 'New-CIPPBackup'
            Parameters    = '{"backupType":"CIPP"}'
            ScheduledTime = '1'
            TaskState     = 'Planned'
            Recurrence    = '1d'
            Tenant        = 'AllTenants'
            ETag          = 'etag-1'
        }
        foreach ($Key in $Overrides.Keys) { $Row[$Key] = $Overrides[$Key] }
        [pscustomobject]$Row
    }
}

Describe 'Start-UserTasksOrchestrator runs a CIPP backup once' {
    BeforeEach {
        $script:Items = [System.Collections.Generic.List[object]]::new()
        $script:Orchestrators = [System.Collections.Generic.List[object]]::new()
        $script:Updates = [System.Collections.Generic.List[object]]::new()
        Mock Get-CippTable { @{ Context = 'stub' } }
        Mock Update-AzDataTableEntity { $script:Updates.Add($Entity) }
        Mock Get-CIPPScheduledTaskNextRun { 0 }
        Mock New-CippQueueEntry { [pscustomobject]@{ RowKey = 'queue-1' } }
        Mock Write-LogMessage {}
        Mock Get-Tenants {
            foreach ($Name in 'a', 'b', 'c') { [pscustomobject]@{ defaultDomainName = "$Name.onmicrosoft.com"; customerId = "cust-$Name" } }
        }
        Mock Expand-CIPPTenantGroups {
            foreach ($Entry in @($TenantFilter)) {
                if ($Entry.value -eq 'group-1') {
                    [pscustomobject]@{ value = 'a.onmicrosoft.com'; type = 'Tenant' }
                    [pscustomobject]@{ value = 'b.onmicrosoft.com'; type = 'Tenant' }
                } else { $Entry }
            }
        }
        Mock Start-CIPPOrchestrator {
            $script:Orchestrators.Add($InputObject)
            foreach ($Item in @($InputObject.Batch)) { $script:Items.Add($Item) }
        }
    }

    It 'runs an all-tenants CIPP backup once as the partner tenant and rewrites the row' {
        Mock Get-CIPPAzDataTableEntity { New-TaskRow }

        Start-UserTasksOrchestrator

        $script:Items.Count | Should -Be 1
        $script:Items[0].TaskInfo.Tenant | Should -Be 'PartnerTenant'
        $script:Items[0].Parameters.TenantFilter | Should -Be 'PartnerTenant'
        $script:Orchestrators[0].PostExecution | Should -BeNullOrEmpty
        $Rewrite = $script:Updates.Where({ $_.Tenant }, 'First')[0]
        $Rewrite.Tenant | Should -Be 'PartnerTenant'
        $Rewrite.Tenants | Should -Be ''
        $Rewrite.TenantGroup | Should -Be ''
    }

    It 'runs a CIPP backup saved with a stored tenant selection once' {
        Mock Get-CIPPAzDataTableEntity {
            New-TaskRow @{ Tenants = '[{"value":"group-1","label":"Group 1","type":"Group"}]'; TenantSelectionVersion = 2; Parameters = '{"backupType":"CIPP","Headers":{"x-ms-client-principal-name":"a@b.c"}}' }
        }

        Start-UserTasksOrchestrator

        $script:Items.Count | Should -Be 1
        $script:Items[0].TaskInfo.Tenant | Should -Be 'PartnerTenant'
        Should -Invoke Expand-CIPPTenantGroups -Times 0
    }

    It 'runs a CIPP backup saved for a tenant group once' {
        Mock Get-CIPPAzDataTableEntity {
            New-TaskRow @{ Tenant = 'group-1'; TenantGroup = '{"value":"group-1","label":"Group 1","type":"Group"}' }
        }

        Start-UserTasksOrchestrator

        $script:Items.Count | Should -Be 1
        $script:Items[0].TaskInfo.Tenant | Should -Be 'PartnerTenant'
        $script:Items[0].TaskInfo.TenantGroup | Should -Be ''
        $script:Updates.Where({ $_.Tenant }, 'First')[0].TenantGroup | Should -Be ''
    }

    It 'still runs a tenant backup for every tenant' {
        Mock Get-CIPPAzDataTableEntity {
            New-TaskRow @{ Name = 'CIPP Backup - AllTenants'; Parameters = '{"backupType":"Scheduled","ScheduledBackupValues":{"users":true}}' }
        }

        Start-UserTasksOrchestrator

        @($script:Items.Parameters.TenantFilter) | Should -Be @('a.onmicrosoft.com', 'b.onmicrosoft.com', 'c.onmicrosoft.com')
        $script:Updates.Where({ $_.Tenant }).Count | Should -Be 0
    }

    It 'leaves other all-tenants tasks fanning out, with or without a tenant parameter' -ForEach @(
        @{ Command = 'Get-CIPPAlertFixture' }
        @{ Command = 'Invoke-TenantlessFixture' }
    ) {
        Mock Get-CIPPAzDataTableEntity { New-TaskRow @{ Command = $Command; Parameters = '{}' } }

        Start-UserTasksOrchestrator

        $script:Items.Count | Should -Be 3
        $script:Updates.Where({ $_.Tenant }).Count | Should -Be 0
    }

    It 'leaves a single-tenant CIPP backup on its tenant' {
        Mock Get-CIPPAzDataTableEntity { New-TaskRow @{ Tenant = 'PartnerTenant' } }

        Start-UserTasksOrchestrator

        $script:Items.Count | Should -Be 1
        $script:Items[0].Parameters.TenantFilter | Should -Be 'PartnerTenant'
        $script:Updates.Where({ $_.Tenant }).Count | Should -Be 0
    }
}
