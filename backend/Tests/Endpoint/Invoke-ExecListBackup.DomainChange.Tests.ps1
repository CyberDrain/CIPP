# A tenant keeps its backup history when its default domain changes: a backup is keyed by the domain
# the tenant had at the time, and carries the customerId, which never changes.

BeforeAll {
    $BackendRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    class HttpResponseContext {
        [int]$StatusCode
        [object]$Body
        [string]$ContentType
        [hashtable]$Headers
    }
    $Accelerators = [psobject].Assembly.GetType('System.Management.Automation.TypeAccelerators')
    if (-not $Accelerators::Get.ContainsKey('HttpStatusCode')) { $Accelerators::Add('HttpStatusCode', [System.Net.HttpStatusCode]) }

    # contoso used to be contoso-old.com; fabrikam later took over fabrikam-reused.com, which contoso had once
    $script:AllTenants = @(
        [pscustomobject]@{ customerId = 'contoso-id'; defaultDomainName = 'contoso.com'; initialDomainName = 'contoso.onmicrosoft.com' }
        [pscustomobject]@{ customerId = 'fabrikam-id'; defaultDomainName = 'fabrikam-reused.com'; initialDomainName = 'fabrikam.onmicrosoft.com' }
    )
    function Get-Tenants {
        param($TenantFilter, [switch]$IncludeErrors)
        $script:AllTenants.Where({
                ($null -eq $script:CippAllowedTenantsStorage.Value -or $script:CippAllowedTenantsStorage.Value -contains $_.customerId) -and
                (-not $TenantFilter -or $TenantFilter -in $_.customerId, $_.defaultDomainName, $_.initialDomainName)
            })
    }
    function Test-CIPPAccess { }
    function Get-CippTable { param($tablename) @{ TableName = $tablename } }
    # Applies the filter as Azure Table does: ordinal comparisons, a missing column never matches, 'and' before 'or'
    function Get-CIPPAzDataTableEntity {
        param($TableName, $Filter, $Property)
        $Calculator = [System.Data.DataTable]::new()
        foreach ($Row in $script:Rows) {
            $Expression = [regex]::Replace($Filter, "(\w+) (eq|gt|lt) '([^']*)'", {
                    param($Term)
                    $Value = $Row.($Term.Groups[1].Value)
                    if ($null -eq $Value) { return 'false' }
                    $Order = [string]::CompareOrdinal($Value, $Term.Groups[3].Value)
                    "$(switch ($Term.Groups[2].Value) { 'eq' { $Order -eq 0 } 'gt' { $Order -gt 0 } 'lt' { $Order -lt 0 } })"
                })
            if ($Calculator.Compute($Expression, '')) {
                if ($Property) { $Row | Select-Object -Property @($Property).Where({ $Row.PSObject.Properties[$_] }) } else { $Row | Select-Object * }
            }
        }
    }

    . (Join-Path $BackendRoot 'Modules/CIPPCore/Public/ConvertTo-CIPPODataFilterValue.ps1')
    . (Join-Path $BackendRoot 'Modules/CIPPCore/Public/Get-CIPPTenantLookup.ps1')
    . (Join-Path $BackendRoot 'Modules/CIPPCore/Public/Get-CIPPTenantPartitionKey.ps1')
    . (Join-Path $BackendRoot 'Modules/CIPPCore/Public/Get-CIPPBackup.ps1')
    . (Join-Path $BackendRoot 'Modules/CIPPCore/Public/Authentication/Select-CippAllowedTenantData.ps1')
    . (Join-Path $BackendRoot 'Modules/CIPPHTTP/Public/Entrypoints/HTTP Functions/CIPP/Core/Invoke-ExecListBackup.ps1')

    $script:Rows = foreach ($Backup in @(
            @{ RowKey = 'contoso.com_2026-12-05-0100'; customerId = 'contoso-id' }
            @{ RowKey = 'contoso-old.com_2026-12-04-0100'; customerId = 'contoso-id'; BackupItems = $null }
            @{ RowKey = 'fabrikam-reused.com_2026-12-03-0100'; customerId = 'contoso-id' }
            @{ RowKey = 'fabrikam-reused.com_2026-12-05-0100'; customerId = 'fabrikam-id' }
            # Taken before backups carried a customerId
            @{ RowKey = 'contoso.onmicrosoft.com_2026-12-01-0100' }
            @{ RowKey = 'contoso-id_2026-12-02-0100' }
            @{ RowKey = 'contoso.com.au_2026-12-01-0100' }
            # A tenant CIPP no longer manages
            @{ RowKey = 'left.com_2026-12-01-0100'; customerId = 'left-id' }
        )) {
        if (-not $Backup.ContainsKey('BackupItems')) { $Backup.BackupItems = '{"users":1}' }
        [pscustomobject](@{ PartitionKey = 'ScheduledBackup'; TenantFilter = ($Backup.RowKey -split '_')[0]; Backup = '{"users":[]}' } + $Backup)
    }
    $script:ContosoBackups = @('contoso-id_2026-12-02-0100', 'contoso-old.com_2026-12-04-0100', 'contoso.com_2026-12-05-0100', 'contoso.onmicrosoft.com_2026-12-01-0100', 'fabrikam-reused.com_2026-12-03-0100')

    function Invoke-List {
        param([hashtable]$Query)
        @((Invoke-ExecListBackup -Request ([pscustomobject]@{ Headers = @{}; Query = [pscustomobject](@{ Type = 'Scheduled' } + $Query); Body = [pscustomobject]@{} })).Body)
    }
}

Describe 'ExecListBackup after a tenant changed its default domain' {
    BeforeEach { $script:CippAllowedTenantsStorage = [pscustomobject]@{ Value = $null } }

    It 'lists the backups taken under an earlier domain, asked for by <Name>' -ForEach @(
        @{ Name = 'default domain'; Tenant = 'contoso.com' }
        @{ Name = 'initial domain'; Tenant = 'contoso.onmicrosoft.com' }
        @{ Name = 'customerId'; Tenant = 'contoso-id' }
    ) {
        $List = Invoke-List @{ NameOnly = 'true'; tenantFilter = $Tenant }
        $List.BackupName | Sort-Object | Should -Be $ContosoBackups
        $List.TenantFilter | Select-Object -Unique | Should -Be 'contoso.com'
        # The customerId column is not one of the backed up items
        ($List | Where-Object BackupName -EQ 'contoso-old.com_2026-12-04-0100').Items | Should -BeNullOrEmpty
        ($List | Where-Object BackupName -EQ 'contoso.com_2026-12-05-0100').Items | Should -Be 'users'
        (Invoke-List @{ tenantFilter = $Tenant }).RowKey | Sort-Object | Should -Be $ContosoBackups
    }

    It 'opens a backup taken under an earlier domain' {
        $Row = Invoke-List @{ tenantFilter = 'contoso.com'; BackupName = 'contoso-old.com_2026-12-04-0100' }
        $Row.RowKey | Should -Be 'contoso-old.com_2026-12-04-0100'
        $Row.Backup | Should -Be '{"users":[]}'
    }

    It 'leaves out a backup another tenant took while it had the domain' {
        (Invoke-List @{ NameOnly = 'true'; tenantFilter = 'fabrikam-reused.com' }).BackupName | Should -Be 'fabrikam-reused.com_2026-12-05-0100'
        Invoke-List @{ tenantFilter = 'fabrikam-reused.com'; BackupName = 'fabrikam-reused.com_2026-12-03-0100' } | Should -BeNullOrEmpty
    }

    It 'lists every backup under All Tenants with the current domain, or the stored one when the tenant is gone' {
        $List = Invoke-List @{ NameOnly = 'true'; tenantFilter = 'AllTenants' }
        $List.Count | Should -Be 8
        ($List | Where-Object BackupName -EQ 'contoso-old.com_2026-12-04-0100').TenantFilter | Should -Be 'contoso.com'
        ($List | Where-Object BackupName -EQ 'left.com_2026-12-01-0100').TenantFilter | Should -Be 'left.com'
    }

    Context 'for a caller limited to <Tenant>' -ForEach @(
        @{ Tenant = 'contoso-id'; Expected = @('contoso-id_2026-12-02-0100', 'contoso-old.com_2026-12-04-0100', 'contoso.com_2026-12-05-0100', 'contoso.onmicrosoft.com_2026-12-01-0100', 'fabrikam-reused.com_2026-12-03-0100') }
        @{ Tenant = 'fabrikam-id'; Expected = @('fabrikam-reused.com_2026-12-05-0100') }
        # In the role, but no longer a tenant CIPP manages
        @{ Tenant = 'left-id'; Expected = @() }
    ) {
        BeforeEach { $script:CippAllowedTenantsStorage.Value = @($Tenant) }

        It 'lists only that tenant''s backups, whatever domain they were taken under' {
            @((Invoke-List @{ NameOnly = 'true' }).BackupName | Sort-Object) | Should -Be $Expected
            @((Invoke-List @{ tenantFilter = 'AllTenants' }).RowKey | Sort-Object) | Should -Be $Expected
        }

        It 'opens no other backup by name' {
            foreach ($Name in $Rows.RowKey) {
                @((Invoke-List @{ BackupName = $Name }).RowKey) | Should -Be @($Expected | Where-Object { $_ -eq $Name })
            }
        }

        It 'gets nothing by naming another tenant' {
            foreach ($Other in $AllTenants.Where({ $_.customerId -ne $Tenant })) {
                (Invoke-List @{ NameOnly = 'true'; tenantFilter = $Other.defaultDomainName }).BackupName | Where-Object { $_ -notin $Expected } | Should -BeNullOrEmpty
                (Invoke-List @{ NameOnly = 'true'; tenantFilter = $Other.customerId }).BackupName | Should -BeNullOrEmpty
            }
        }
    }
}
