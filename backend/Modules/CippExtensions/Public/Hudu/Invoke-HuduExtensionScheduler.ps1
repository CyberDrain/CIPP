function Invoke-HuduExtensionScheduler {
    <#
    .SYNOPSIS
        Queues one Hudu sync per mapped tenant, at most four at a time
    .DESCRIPTION
        Start-ExtensionOrchestrator calls this every two hours; it runs once the stored next sync time
        (Config table, HuduSync) has passed, then sets it a day ahead. -Force runs it straight away.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        [switch]$Force,
        $Headers
    )

    $ConfigTable = Get-CIPPTable -TableName Config
    $State = Get-CIPPAzDataTableEntity @ConfigTable -Filter "PartitionKey eq 'HuduSync' and RowKey eq 'HuduSync'"
    if (-not $Force -and $State.NextSync -and [DateTimeOffset]::UtcNow.ToUnixTimeSeconds() -lt [int64]$State.NextSync) { return }

    # Removes the per-tenant daily tasks earlier versions created, so they stop running beside this fan-out
    Register-CIPPExtensionScheduledTasks -Extensions 'Hudu'

    $TenantDomains = @{}
    foreach ($Tenant in Get-Tenants -IncludeErrors) { $TenantDomains[$Tenant.customerId] = $Tenant.defaultDomainName }
    $MappingTable = Get-CIPPTable -TableName CippMapping
    $Batch = @(foreach ($Mapping in Get-CIPPAzDataTableEntity @MappingTable -Filter "PartitionKey eq 'HuduMapping'") {
            $Domain = $TenantDomains[$Mapping.RowKey]
            if ($Domain -and $Mapping.IntegrationId) {
                [PSCustomObject]@{ FunctionName = 'CippExtensionData'; TenantFilter = $Domain; Extension = 'Hudu' }
            }
        })

    $Queued = 'queued'
    if ($Batch.Count) {
        $InstanceId = Start-CIPPOrchestrator -InputObject ([PSCustomObject]@{
                OrchestratorName = 'HuduOrchestrator'
                AllowCollision   = $false
                MaxConcurrency   = 4
                Batch            = $Batch
            })
        if ("$InstanceId" -like '*-Skipped') { $Queued = 'skipped (a Hudu sync is still running)' }
    }

    # 23 hours, so the two-hourly check that falls a day later still runs it
    Add-CIPPAzDataTableEntity @ConfigTable -Entity @{ PartitionKey = 'HuduSync'; RowKey = 'HuduSync'; NextSync = [DateTimeOffset]::UtcNow.AddHours(23).ToUnixTimeSeconds() } -Force

    $Message = "Hudu synchronization $Queued for $($Batch.Count) tenants"
    Write-LogMessage -headers $Headers -API 'HuduSync' -tenant 'Global' -message $Message -Sev 'Info'
    $Message
}
