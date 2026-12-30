# A row that cannot be parsed is skipped; running out of memory while parsing stops the read instead of returning partial data.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    Add-Type -Path (Join-Path $RepoRoot 'Shared/CIPPSharp/bin/CIPPSharp.dll')
    # Reads as JSON once (the blank-row check), then fails the parse call with OutOfMemoryException
    Add-Type -TypeDefinition 'public class CippOomOnParseRow { int Reads; public override string ToString() { if (++Reads > 1) throw new System.OutOfMemoryException(); return "{}"; } }'
    function Get-CippTable { param($tablename) @{ TableName = $tablename } }
    function Get-CIPPAzDataTableEntity { param($TableName, $Filter) }
    function Get-CIPPPagedTableRows { param($Table, $PartitionKeys, $RowKeyGe, $RowKeyLt, $PageSize, $ContinuationToken) }
    function Write-LogMessage { param($API, $tenant, $message, $sev) }
    function ConvertTo-CIPPODataFilterValue { param($Value, $Type) $Value }
    function Get-Tenants { param($TenantFilter) [pscustomobject]@{ customerId = 'id'; defaultDomainName = 'contoso.com' } }
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/New-CIPPDbRequest.ps1')
}

Describe 'New-CIPPDbRequest row parsing' {
    BeforeEach { $script:CIPPDbRequestTenantCache = @{} }

    It 'skips an unparseable row and keeps the rest' {
        $Rows = @([pscustomobject]@{ Data = 'not json' }, [pscustomobject]@{ Data = '{"id":"a","x":1}' })
        $Result = @(New-CIPPDbRequest -TenantFilter 'contoso.com' -Type 'Users' -Rows $Rows -Fields 'id')
        $Result.Count | Should -Be 1
        $Result[0].id | Should -Be 'a'
        $Result[0].PSObject.Properties['x'] | Should -BeNullOrEmpty
    }

    It 'throws OutOfMemoryException instead of skipping the row' {
        $Rows = @([pscustomobject]@{ Data = '{"id":"a"}' }, [pscustomobject]@{ Data = [CippOomOnParseRow]::new() })
        { New-CIPPDbRequest -TenantFilter 'contoso.com' -Type 'Users' -Rows $Rows } | Should -Throw -ExceptionType ([System.OutOfMemoryException]) -ExpectedMessage "*'Users'*'contoso.com'*"
    }

    It 'throws OutOfMemoryException on the paged read too' {
        Mock Get-CIPPPagedTableRows { [pscustomobject]@{ Rows = @([pscustomobject]@{ Data = [CippOomOnParseRow]::new() }); NextToken = $null } }
        { New-CIPPDbRequest -TenantFilter 'contoso.com' -Type 'Users' -PageSize 10 } | Should -Throw -ExceptionType ([System.OutOfMemoryException])
    }
}
