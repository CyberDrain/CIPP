BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    function Set-CIPPDBCacheThings { param($TenantFilter) }
    function Get-CIPPBaselineCommand { param($Name) }
    function Get-CIPPDbItem { param($TenantFilter, $Type, [switch]$CountsOnly) }
    function Get-CippTable { param($tablename) @{ TableName = $tablename } }
    function ConvertTo-CIPPODataFilterValue { param($Value) $Value }
    function Add-CIPPAzDataTableEntity { param($TableName, $Entity, [switch]$Force) }
    function Get-CIPPAzDataTableEntity { param($TableName, $Filter) }
    function Remove-CIPPAzDataTableEntity { param($TableName, $Entity, [switch]$Force) }

    . (Join-Path $RepoRoot 'Modules/CIPPBaselines/Public/Helpers/Wait-CIPPBaselineCacheReady.ps1')

    $script:Definition = [pscustomobject]@{ read = [pscustomobject]@{ cacheType = 'Things' } }
}

Describe 'Wait-CIPPBaselineCacheReady lock claim' {
    BeforeEach {
        Mock Get-CIPPBaselineCommand { 'Set-CIPPDBCacheThings' }
        Mock Get-CIPPDbItem { $null }
        Mock Set-CIPPDBCacheThings {}
        Mock Remove-CIPPAzDataTableEntity {}
        Mock Start-Sleep {}
    }

    It 'collects when the claim fails but no peer holds the lock' {
        Mock Add-CIPPAzDataTableEntity { throw 'InternalError' } -ParameterFilter { -not $Force }
        Mock Get-CIPPAzDataTableEntity { $null }

        Wait-CIPPBaselineCacheReady -TenantFilter 'contoso.com' -Definition $script:Definition -RunId 'r1' | Should -BeTrue

        Should -Invoke Set-CIPPDBCacheThings -Times 1 -Exactly
        Should -Invoke Start-Sleep -Times 0 -Exactly
    }

    It 'waits for a live peer instead of collecting' {
        Mock Add-CIPPAzDataTableEntity { throw 'EntityAlreadyExists' } -ParameterFilter { -not $Force }
        $script:Reads = 0
        Mock Get-CIPPAzDataTableEntity {
            $script:Reads++
            if ($script:Reads -le 2) { [pscustomobject]@{ LockedAt = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds() } }
        }

        Wait-CIPPBaselineCacheReady -TenantFilter 'contoso.com' -Definition $script:Definition -RunId 'r1' | Should -BeTrue

        Should -Invoke Set-CIPPDBCacheThings -Times 0 -Exactly
        Should -Invoke Start-Sleep -Times 2 -Exactly
    }
}
