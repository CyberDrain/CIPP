# A CIPP backup must carry the rows nothing else can recreate: CIPP users with manual roles,
# tenant exclusions and direct tenants. GDAP tenants are rebuilt from Graph and stay out.
# Each backup is one gzipped blob of JSON lines; the table row only points at it.

BeforeAll {
    $BackendRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    Add-Type -Path (Join-Path $BackendRoot 'Shared/CIPPSharp/bin/CIPPSharp.dll')

    function Get-CippTable { param($tablename) @{ TableName = $tablename } }
    function Get-CIPPAzDataTableEntity {
        param($TableName, $Filter, $Property, [switch]$Stream)
        switch ($TableName) {
            'allowedUsers' {
                [pscustomobject]@{ PartitionKey = 'User'; RowKey = 'tech@contoso.com'; ManualRoles = '["editor"]'; ETag = 'e'; Timestamp = [DateTimeOffset]::UtcNow }
                [pscustomobject]@{ PartitionKey = 'User'; RowKey = '_lastSync'; Value = 'x' }
            }
            'Config' {
                [pscustomobject]@{ PartitionKey = 'OffloadFunctions'; RowKey = 'OffloadFunctions'; state = $true }
                [pscustomobject]@{ PartitionKey = 'InstanceProperties'; RowKey = 'x'; Results = 'dropped'; Value = 'kept' }
            }
            'BecReports' {
                [pscustomobject]@{ PartitionKey = 'contoso.com'; RowKey = 'BEC-20260901000000-abc123'; Status = 'Completed' }
            }
            { $_ -in 'BecResults', 'NhiResults' } {
                $script:ResultReads.Add("$TableName|$Filter|$($Property -join ',')")
                $Id = if ($TableName -eq 'BecResults') { 'BEC-20260901000000-abc123' } else { 'NHI-20260901000000-def456' }
                if ($Property) {
                    # Key-only read: raw rows, part rows included
                    [pscustomobject]@{ PartitionKey = 'contoso.com'; RowKey = $Id }
                    [pscustomobject]@{ PartitionKey = 'contoso.com'; RowKey = "$Id-part1" }
                } else {
                    # A point read finds part rows by RowKey prefix, so a longer key can come back too
                    [pscustomobject]@{ PartitionKey = 'contoso.com'; RowKey = $Id; Results = $(if ($TableName -eq 'BecResults') { '{"Score":{"Value":80}}' } else { '{"Score":{"Value":50}}' }) }
                    [pscustomobject]@{ PartitionKey = 'contoso.com'; RowKey = "$($Id)x"; Results = 'other' }
                }
            }
            'Tenants' {
                # The real table applies the filter; assert it asks for the right rows and serve them.
                $script:TenantFilterUsed = $Filter
                [pscustomobject]@{ PartitionKey = 'Tenants'; RowKey = 'direct-id'; customerId = 'direct-id'; defaultDomainName = 'direct.com'; initialDomainName = 'direct.onmicrosoft.com'; displayName = 'Direct'; delegatedPrivilegeStatus = 'directTenant'; directTenantUserPrincipalName = 'svc@direct.com'; directTenantAuthDate = [DateTimeOffset]::new(2026, 1, 1, 9, 30, 0, [TimeSpan]::Zero); Excluded = $false; LastGraphError = 'stale'; RequiresRefresh = $false }
                [pscustomobject]@{ PartitionKey = 'Tenants'; RowKey = 'excl-id'; customerId = 'excl-id'; defaultDomainName = 'excl.com'; displayName = 'Excluded'; delegatedPrivilegeStatus = 'granularDelegatedAdminPrivileges'; Excluded = $true; ExcludeUser = 'admin'; domains = 'a,b' }
            }
        }
    }
    function New-CIPPAzStorageRequest { }
    function Add-CIPPAzDataTableEntity { param($TableName, $Entity, [switch]$Force) $script:Row = $Entity }
    function New-CIPPBackupTask {
        param($Task, $TenantFilter)
        $script:TaskTenant = $TenantFilter
        switch ($Task) {
            'users' { [pscustomobject]@{ id = 'u1' }; [pscustomobject]@{ id = 'u2' } }
            'ca' { '{"displayName":"Block legacy"}' }
            'broken' { [pscustomobject]@{ id = 'half' }; throw 'Graph failed part way' }
        }
    }
    function Get-Tenants {
        param($TenantFilter)
        switch ($TenantFilter) {
            { $_ -in 'contoso.com', 'contoso-id' } { [pscustomobject]@{ customerId = 'contoso-id'; defaultDomainName = 'contoso.com' } }
            'shared.com' { [pscustomobject]@{ customerId = 'first-id' }, [pscustomobject]@{ customerId = 'second-id' } }
        }
    }
    function Write-LogMessage { }
    function Get-CippException { param($Exception) @{ NormalizedError = "$Exception" } }
    function Push-CIPPBackupReplication { param($BackupType, $BlobName, $Resource, $Headers) $script:Replicated = $Resource }
    function Write-CIPPBackupBlob {
        [CmdletBinding()]
        param([string]$Resource, [Parameter(ValueFromPipeline = $true)]$InputObject, $ConnectionString)
        begin { $script:Written = [System.Collections.Generic.List[object]]::new(); $script:Resource = $Resource }
        process { $script:Written.Add($InputObject) }
    }

    . (Join-Path $BackendRoot 'Modules/CIPPCore/Public/New-CIPPBackup.ps1')
    $script:OriginalStorage = $env:AzureWebJobsStorage
    $env:AzureWebJobsStorage = 'UseDevelopmentStorage=true'
    $script:ResultReads = [System.Collections.Generic.List[string]]::new()
    $script:Result = New-CIPPBackup -backupType 'CIPP'
    $script:Rows = @($script:Written)
}

AfterAll {
    $env:AzureWebJobsStorage = $script:OriginalStorage
}

Describe 'New-CIPPBackup storage destination' {
    It 'takes no caller-supplied connection string, so a backup only goes to CIPP storage' {
        { New-CIPPBackup -backupType 'CIPP' -ConnectionString 'DefaultEndpointsProtocol=https;AccountName=attacker;AccountKey=x' } | Should -Throw
    }

    It 'writes one gzipped blob and points the table row and the replica at it' {
        $Result.BackupName | Should -Match '^CIPPBackup_\d{4}-\d{2}-\d{2}-\d{4}$'
        $Resource | Should -Be "cipp-backups/$($Result.BackupName).ndjson.gz"
        $Replicated | Should -Be $Resource
        $Row.Backup | Should -Be "http://127.0.0.1:10000/devstoreaccount1/$Resource"
        $Row.BackupIsBlob | Should -BeTrue
    }
}

Describe 'New-CIPPBackup CIPP backup contents' {
    It 'includes CIPP users and leaves out sync bookkeeping rows' {
        $Users = @($Rows | Where-Object table -EQ 'allowedUsers')
        $Users.Count | Should -Be 1
        $Users[0].RowKey | Should -Be 'tech@contoso.com'
        $Users[0].ManualRoles | Should -Be '["editor"]'
    }

    It 'drops the row metadata and adds the table as the last property' {
        $User = $Rows | Where-Object table -EQ 'allowedUsers'
        $User.PSObject.Properties.Name -join ',' | Should -Be 'PartitionKey,RowKey,ManualRoles,table'
    }

    It 'leaves out the offload settings and Results outside the result tables' {
        $Config = @($Rows | Where-Object table -EQ 'Config')
        $Config.Count | Should -Be 1
        $Config[0].Value | Should -Be 'kept'
        $Config[0].PSObject.Properties.Name | Should -Not -Contain 'Results'
    }

    It 'asks the tenants table only for excluded and direct tenants' {
        $TenantFilterUsed | Should -Match "Excluded eq true or delegatedPrivilegeStatus eq 'directTenant'"
    }

    It 'keeps what a direct tenant needs and marks it for refresh' {
        $Direct = $Rows | Where-Object { $_.table -eq 'Tenants' -and $_.RowKey -eq 'direct-id' }
        $Direct.delegatedPrivilegeStatus | Should -Be 'directTenant'
        $Direct.initialDomainName | Should -Be 'direct.onmicrosoft.com'
        $Direct.directTenantUserPrincipalName | Should -Be 'svc@direct.com'
        $Direct.RequiresRefresh | Should -BeTrue
        $Direct.PSObject.Properties.Name | Should -Not -Contain 'LastGraphError'
    }

    It 'writes the direct tenant auth date as a UTC string, as the restore reads it' {
        $Direct = $Rows | Where-Object { $_.table -eq 'Tenants' -and $_.RowKey -eq 'direct-id' }
        $Parsed = [CIPP.CippJson]::ConvertFromJson([CIPP.CippJson]::ToJson($Direct, 10))
        $Parsed.directTenantAuthDate.Kind | Should -Be 'Utc'
        $Parsed.directTenantAuthDate | Should -Be ([datetime]::new(2026, 1, 1, 9, 30, 0, [DateTimeKind]::Utc))
    }

    It 'keeps an excluded tenant as exclusion state only' {
        $Excluded = $Rows | Where-Object { $_.table -eq 'Tenants' -and $_.RowKey -eq 'excl-id' }
        $Excluded.Excluded | Should -BeTrue
        $Excluded.PSObject.Properties.Name | Should -Not -Contain 'delegatedPrivilegeStatus'
        $Excluded.PSObject.Properties.Name | Should -Not -Contain 'domains'
    }

    It 'includes BEC and NHI report tables and preserves Results payloads on the results tables' {
        ($Rows | Where-Object table -EQ 'BecReports').RowKey | Should -Be 'BEC-20260901000000-abc123'
        @($Rows | Where-Object table -EQ 'BecResults').RowKey | Should -Be @('BEC-20260901000000-abc123')
        ($Rows | Where-Object table -EQ 'BecResults').Results | Should -Be '{"Score":{"Value":80}}'
        ($Rows | Where-Object table -EQ 'NhiResults').Results | Should -Be '{"Score":{"Value":50}}'
    }

    It 'reads results one at a time: keys first, then a point read per result, never the part rows' {
        @($ResultReads | Where-Object { $_ -like 'BecResults|*' }) | Should -Be @(
            'BecResults||PartitionKey,RowKey'
            "BecResults|PartitionKey eq 'contoso.com' and RowKey eq 'BEC-20260901000000-abc123'|"
        )
    }
}

Describe 'New-CIPPBackup tenant backup' {
    It 'writes one line per entry, each naming its item, and records the items on the row' {
        $null = New-CIPPBackup -backupType 'Scheduled' -TenantFilter 'contoso.com' -ScheduledBackupValues @{ users = $true }

        $Row.TenantFilter | Should -Be 'contoso.com'
        $Row.customerId | Should -Be 'contoso-id'
        $Row.RowKey | Should -Match '^contoso\.com_'
        $Resource | Should -Be "scheduled-backups/$($Row.RowKey).ndjson.gz"
        @($Written).Count | Should -Be 2
        $Written[0].item | Should -Be 'users'
        $Written[1].data.id | Should -Be 'u2'
        ($Row.BackupItems | ConvertFrom-Json).users | Should -Be 2
    }

    It 'backs up a schedule stored by customerId under the current default domain' {
        $null = New-CIPPBackup -backupType 'Scheduled' -TenantFilter 'contoso-id' -ScheduledBackupValues @{ users = $true }

        $Row.TenantFilter | Should -Be 'contoso.com'
        $Row.customerId | Should -Be 'contoso-id'
        $Row.RowKey | Should -Match '^contoso\.com_'
        $script:TaskTenant | Should -Be 'contoso.com'
    }

    It 'keeps string entries as they are' {
        $null = New-CIPPBackup -backupType 'Scheduled' -TenantFilter 'contoso.com' -ScheduledBackupValues ([ordered]@{ ca = $true })
        $Written[0].data | Should -BeExactly '{"displayName":"Block legacy"}'
    }

    It 'leaves an item whose capture failed out of the row, as a JSON backup left it out' {
        $null = New-CIPPBackup -backupType 'Scheduled' -TenantFilter 'contoso.com' -ScheduledBackupValues ([ordered]@{ users = $true; broken = $true })
        $Items = $Row.BackupItems | ConvertFrom-Json
        $Items.users | Should -Be 2
        $Items.PSObject.Properties.Name | Should -Not -Contain 'broken'
    }

    It 'leaves out a component that is switched off in the schedule' {
        # The scheduler hands the stored JSON over as a hashtable.
        $Values = '{"users":false,"ca":true}' | ConvertFrom-Json -AsHashtable
        $null = New-CIPPBackup -backupType 'Scheduled' -TenantFilter 'contoso.com' -ScheduledBackupValues $Values

        @($Written | Select-Object -ExpandProperty item) | Should -Be @('ca')
        ($Row.BackupItems | ConvertFrom-Json).PSObject.Properties.Name | Should -Be @('ca')
    }

    It 'fails when a component could not be captured and no other has entries' {
        $script:Row = $null
        $Result = New-CIPPBackup -backupType 'Scheduled' -TenantFilter 'contoso.com' -ScheduledBackupValues ([ordered]@{ broken = $true; CippCustomVariables = $true })
        $Result.Results | Should -Match 'Backup Creation failed.*broken failed: Graph failed part way'
        $Row | Should -BeNullOrEmpty
    }

    It 'succeeds when the components have no entries' {
        $null = New-CIPPBackup -backupType 'Scheduled' -TenantFilter 'contoso.com' -ScheduledBackupValues @{ CippCustomVariables = $true }
        ($Row.BackupItems | ConvertFrom-Json).CippCustomVariables | Should -Be 0
    }

    It 'records no tenant id when the tenant filter matches <Case>' -ForEach @(
        @{ Case = 'no tenant'; Filter = 'unknown.com' }
        @{ Case = 'more than one tenant'; Filter = 'shared.com' }
    ) {
        $null = New-CIPPBackup -backupType 'Scheduled' -TenantFilter $Filter -ScheduledBackupValues @{ users = $true }

        $Row.TenantFilter | Should -Be $Filter
        $Row.Keys | Should -Not -Contain 'customerId'
    }

    It 'commits nothing and writes no row when the upload fails' {
        $script:Row = $null
        Mock Write-CIPPBackupBlob { throw [System.Management.Automation.ErrorRecord]::new([System.Exception]::new('upload failed'), 'CIPPBackupUploadFailed', 'WriteError', $null) }
        $Result = New-CIPPBackup -backupType 'Scheduled' -TenantFilter 'contoso.com' -ScheduledBackupValues @{ users = $true }
        $Result.Results | Should -Match 'Backup Creation failed'
        $Row | Should -BeNullOrEmpty
    }
}
