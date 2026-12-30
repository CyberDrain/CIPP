BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    function New-GraphGetRequest { param($uri, $tenantid) }
    function Write-AlertTrace { param($cmdletName, $tenantFilter, $data) }

    . (Join-Path $RepoRoot 'Modules/CIPPAlerts/Public/Alerts/Get-CIPPAlertStaleEntraDevices.ps1')
}

Describe 'Get-CIPPAlertStaleEntraDevices' {
    BeforeEach {
        $script:Rows = @()
        Mock Write-AlertTrace { $script:Rows = @($data) }
        Mock New-GraphGetRequest {
            [pscustomobject]@{ id = '1'; displayName = 'Old laptop'; approximateLastSignInDateTime = [datetime]::UtcNow.AddDays(-200); trustType = 'Workplace'; accountEnabled = $true; isManaged = $true; isCompliant = $true }
            [pscustomobject]@{ id = '2'; displayName = 'Never used'; approximateLastSignInDateTime = $null; trustType = $null; accountEnabled = $false; isManaged = $null; isCompliant = $null }
            [pscustomobject]@{ id = '3'; displayName = 'Disabled'; approximateLastSignInDateTime = [datetime]::UtcNow.AddDays(-100); trustType = 'AzureAd'; accountEnabled = $false; isManaged = $false; isCompliant = $false }
            [pscustomobject]@{ id = '4'; displayName = 'In use'; approximateLastSignInDateTime = [datetime]::UtcNow.AddDays(-1); trustType = 'AzureAd'; accountEnabled = $true }
        }
        Get-CIPPAlertStaleEntraDevices -InputValue @{ DaysSinceLastActivity = '90' } -TenantFilter 'contoso.onmicrosoft.com'
    }

    It 'does not give a never-active device the values of the device before it' {
        $script:Rows.Id -join ',' | Should -Be '1,2,3'
        $script:Rows[1].DaysSinceLastActivity | Should -Be 'N/A'
        $script:Rows[1].JoinType | Should -Be 'N/A'
        $script:Rows[2].DaysSinceLastActivity | Should -Be 100
        $script:Rows[2].JoinType | Should -Be 'Entra joined'
    }

    It 'shows False for disabled, unmanaged and non-compliant devices, and N/A only when Graph has no value' {
        $script:Rows[2].Enabled | Should -BeFalse
        $script:Rows[2].Managed | Should -BeFalse
        $script:Rows[2].Compliant | Should -BeFalse
        $script:Rows[1].Enabled | Should -BeFalse
        $script:Rows[1].Managed | Should -Be 'N/A'
        $script:Rows[1].Compliant | Should -Be 'N/A'
        $script:Rows[0].Compliant | Should -BeTrue
    }

    It 'reports an empty result when no device is stale' {
        Mock New-GraphGetRequest { [pscustomobject]@{ id = '4'; displayName = 'In use'; approximateLastSignInDateTime = [datetime]::UtcNow.AddDays(-1); trustType = 'AzureAd'; accountEnabled = $true } }
        Mock Write-AlertTrace { }
        Get-CIPPAlertStaleEntraDevices -TenantFilter 'fabrikam.onmicrosoft.com'
        Should -Invoke Write-AlertTrace -Times 1 -Exactly -ParameterFilter { $tenantFilter -eq 'fabrikam.onmicrosoft.com' -and -not $data }
    }

    It 'does not resolve open alerts when Graph fails' {
        Mock New-GraphGetRequest { throw 'Forbidden' }
        Get-CIPPAlertStaleEntraDevices -TenantFilter 'fabrikam.onmicrosoft.com'
        Should -Invoke Write-AlertTrace -Times 0 -Exactly -ParameterFilter { $tenantFilter -eq 'fabrikam.onmicrosoft.com' }
    }
}
