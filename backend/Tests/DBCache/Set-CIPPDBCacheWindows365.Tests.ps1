BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    function Test-CIPPTenantHasWindows365 { param($TenantFilter) }
    function New-GraphGetRequest { param($uri, $tenantid, $extraHeaders) }
    function Add-CIPPDbItem { param($TenantFilter, $Type, $Data, [switch]$AddCount, [switch]$ClearOnEmpty) }
    function Write-LogMessage { param($API, $tenant, $message, $sev, $LogData) }
    function Get-CippException { param($Exception) }
    . (Join-Path $RepoRoot 'Modules/CIPPDB/Public/DBCache/Set-CIPPDBCacheWindows365ProvisioningPolicies.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPDB/Public/DBCache/Set-CIPPDBCacheWindows365UserSettings.ps1')
}

Describe 'Windows 365 cache collectors' -ForEach @(
    @{ Collector = 'Set-CIPPDBCacheWindows365ProvisioningPolicies'; Type = 'Windows365ProvisioningPolicies'; Path = 'provisioningPolicies' }
    @{ Collector = 'Set-CIPPDBCacheWindows365UserSettings'; Type = 'Windows365UserSettings'; Path = 'userSettings' }
) {
    BeforeEach {
        Mock Add-CIPPDbItem { }
        Mock Write-LogMessage { }
        Mock New-GraphGetRequest { [PSCustomObject]@{ id = 'p1'; assignments = @() } }
    }

    It '<Collector> caches the tenant''s items with their assignments' {
        Mock Test-CIPPTenantHasWindows365 { $true }

        & $Collector -TenantFilter 'contoso.com'

        Should -Invoke New-GraphGetRequest -Times 1 -Exactly -ParameterFilter { $uri -eq "https://graph.microsoft.com/beta/deviceManagement/virtualEndpoint/$Path`?`$expand=assignments" }
        Should -Invoke Add-CIPPDbItem -Times 1 -Exactly -ParameterFilter { $Type -eq $Type -and @($Data).Count -eq 1 }
    }

    It 'reads provisioning policies with every geography, including newer ones' -Skip:($Path -ne 'provisioningPolicies') {
        Mock Test-CIPPTenantHasWindows365 { $true }
        & $Collector -TenantFilter 'contoso.com'
        Should -Invoke New-GraphGetRequest -Times 1 -Exactly -ParameterFilter { $extraHeaders.Prefer -eq 'include-unknown-enum-members' }
    }

    It '<Collector> records an empty set for a tenant without Windows 365, without asking Microsoft' {
        Mock Test-CIPPTenantHasWindows365 { $false }

        & $Collector -TenantFilter 'contoso.com'

        Should -Invoke New-GraphGetRequest -Times 0 -Exactly
        Should -Invoke Add-CIPPDbItem -Times 1 -Exactly -ParameterFilter { @($Data | Where-Object { $_ }).Count -eq 0 -and $ClearOnEmpty }
    }
}
