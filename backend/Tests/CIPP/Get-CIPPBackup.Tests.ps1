# A tenant's backups are found by RowKey range, so the range must end where the tenant name ends:
# example.com is also the start of example.com.au.

BeforeAll {
    $BackendRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    function Get-CippTable { param($tablename) @{ TableName = $tablename } }
    # No tenant is known to CIPP here, so only the RowKey range can find a backup
    function Get-CIPPTenantLookup { @{} }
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
            if ($Calculator.Compute($Expression, '')) { $Row }
        }
    }

    . (Join-Path $BackendRoot 'Modules/CIPPCore/Public/ConvertTo-CIPPODataFilterValue.ps1')
    . (Join-Path $BackendRoot 'Modules/CIPPCore/Public/Get-CIPPTenantPartitionKey.ps1')
    . (Join-Path $BackendRoot 'Modules/CIPPCore/Public/Get-CIPPBackup.ps1')

    $script:Rows = foreach ($Key in @(
            'example.co_2026-12-01-0100'
            'example.com_2026-12-01-0100'
            'example.com_2026-12-02-0100'
            'example.com_2026-12-02-0100-part1'
            'example.com.au_2026-12-01-0100'
            'example.community_2026-12-01-0100'
            'other.com_2026-12-01-0100'
        )) {
        [pscustomobject]@{ PartitionKey = 'ScheduledBackup'; RowKey = $Key }
    }
}

Describe 'Get-CIPPBackup for one tenant' {
    It 'lists only the backups of <Tenant>, not of tenants whose name starts the same' -ForEach @(
        @{ Tenant = 'example.co'; Expected = @('example.co_2026-12-01-0100') }
        @{ Tenant = 'example.com'; Expected = @('example.com_2026-12-01-0100', 'example.com_2026-12-02-0100') }
        @{ Tenant = 'example.com.au'; Expected = @('example.com.au_2026-12-01-0100') }
    ) {
        (Get-CIPPBackup -Type 'Scheduled' -TenantFilter $Tenant -NameOnly).RowKey | Should -Be $Expected
    }

    It 'lists every tenant for All Tenants' {
        @(Get-CIPPBackup -Type 'Scheduled' -TenantFilter 'AllTenants' -NameOnly).Count | Should -Be 6
    }
}
