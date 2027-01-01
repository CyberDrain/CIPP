BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    function Get-CIPPTable { param($tablename) @{ TableName = $tablename } }
    function Get-CIPPAzDataTableEntity { param($TableName, $Filter) }
    function Remove-CIPPAzDataTableEntity { param($TableName, $Entity, [switch]$Force) }
    function Add-CIPPAzDataTableEntity { param($TableName, $Entity, [switch]$Force) }
    function Write-LogMessage { param($API, $tenant, $message, $Sev, $headers, $LogData) }
    function Get-CippException { param($Exception) @{ NormalizedError = "$Exception" } }

    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Test-CIPPRerun.ps1')
}

Describe 'Test-CIPPRerun -ClearAll' {
    BeforeEach {
        Mock Get-CIPPAzDataTableEntity { @([pscustomobject]@{ PartitionKey = 'contoso.com'; RowKey = 'Standard_X' }) }
        Mock Remove-CIPPAzDataTableEntity {}
    }

    It 'clears only the tenant''s entries of that type' {
        Test-CIPPRerun -ClearAll -TenantFilter 'contoso.com' -Type 'Standard' | Should -BeFalse

        Should -Invoke Get-CIPPAzDataTableEntity -Times 1 -Exactly
        Should -Invoke Get-CIPPAzDataTableEntity -Times 1 -Exactly -ParameterFilter {
            $Filter -eq "PartitionKey eq 'contoso.com' and RowKey ge 'Standard_' and RowKey le 'Standard_~'"
        }
        Should -Invoke Remove-CIPPAzDataTableEntity -Times 1 -Exactly -ParameterFilter { $Entity.RowKey -eq 'Standard_X' }
    }

    It 'clears that type across tenants for AllTenants, without reading other types' {
        Test-CIPPRerun -ClearAll -TenantFilter 'AllTenants' -Type 'Standard' | Should -BeFalse

        Should -Invoke Get-CIPPAzDataTableEntity -Times 1 -Exactly -ParameterFilter {
            $Filter -eq "RowKey ge 'Standard_' and RowKey le 'Standard_~'"
        }
    }
}
