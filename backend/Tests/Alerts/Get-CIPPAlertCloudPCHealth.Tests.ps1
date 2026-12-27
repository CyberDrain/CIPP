BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    function Get-CIPPTenantCapabilities { param($TenantFilter) }
    function New-GraphGetRequest { param($uri, $tenantid) }
    function Write-AlertTrace { param($cmdletName, $tenantFilter, $data) }
    function Write-LogMessage { param($API, $tenant, $message, $sev, $LogData) }
    function Get-CippException { param($Exception) @{ NormalizedError = "$Exception" } }
    . (Join-Path $RepoRoot 'Modules/CIPPAlerts/Public/Alerts/Get-CIPPAlertCloudPCHealth.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Windows365/Test-CIPPTenantHasWindows365.ps1')

    function New-CloudPC {
        param($Id, $Status = 'provisioned', $Connection = 'available', $User = 'user@contoso.com', $GraceEnd)
        [pscustomobject]@{
            id                     = $Id
            displayName            = "CPC $Id"
            userPrincipalName      = $User
            status                 = $Status
            gracePeriodEndDateTime = $GraceEnd
            connectivityResult     = [pscustomobject]@{ status = $Connection; failedHealthCheckItems = @([pscustomobject]@{ displayName = 'Azure AD device join' }) }
        }
    }
}

Describe 'Get-CIPPAlertCloudPCHealth' {
    BeforeEach {
        $script:Data = 'not called'
        # The plan name carries a trailing zero-width space, as Windows 365 returns it.
        Mock Get-CIPPTenantCapabilities { [pscustomobject]@{ INTUNE_A = $true; "CPC_E_8C_32GB_512GB$([char]0x200B)" = $true } }
        Mock Write-AlertTrace { $script:Data = @(foreach ($Item in $data) { $Item }) }
        Mock Write-LogMessage { }
    }

    It 'reports Cloud PCs in their grace period, failed ones and ones failing the connection check' {
        Mock New-GraphGetRequest {
            New-CloudPC -Id 'a' -Status 'inGracePeriod' -GraceEnd '2026-12-30T10:00:00Z'
            New-CloudPC -Id 'b' -Status 'failed'
            New-CloudPC -Id 'c' -Connection 'unavailable'
            New-CloudPC -Id 'd'
        }

        Get-CIPPAlertCloudPCHealth -TenantFilter 'contoso.com'

        @($script:Data.Id) | Should -Be @('a-gracePeriod', 'b-failed', 'c-connection')
        $script:Data[0].Message | Should -BeLike '*2026-12-30 10:00 UTC*'
        $script:Data[2].Message | Should -BeLike '*Azure AD device join*'
    }

    It 'keeps two Cloud PCs of one user, and two findings on one Cloud PC, as separate alerts' {
        Mock New-GraphGetRequest {
            New-CloudPC -Id 'a' -Status 'inGracePeriod' -Connection 'unavailable'
            New-CloudPC -Id 'b' -Status 'failed'
        }

        Get-CIPPAlertCloudPCHealth -TenantFilter 'contoso.com'

        @($script:Data.Id) | Should -Be @('a-gracePeriod', 'a-connection', 'b-failed')
        @($script:Data.PSObject.Properties.Name) | Should -Not -Contain 'UserPrincipalName'
    }

    It 'reports an empty result when every Cloud PC is healthy, so open alerts resolve' {
        Mock New-GraphGetRequest { New-CloudPC -Id 'a' }

        Get-CIPPAlertCloudPCHealth -TenantFilter 'contoso.com'

        Should -Invoke Write-AlertTrace -Times 1 -Exactly
        @($script:Data).Count | Should -Be 0
    }

    It 'skips a tenant without Windows 365 without calling Graph' {
        Mock Get-CIPPTenantCapabilities { [pscustomobject]@{ INTUNE_A = $true } }
        Mock New-GraphGetRequest { }

        Get-CIPPAlertCloudPCHealth -TenantFilter 'contoso.com'

        Should -Invoke New-GraphGetRequest -Times 0 -Exactly
        Should -Invoke Write-AlertTrace -Times 0 -Exactly
    }

    It 'does not resolve open alerts when the Cloud PCs cannot be read, and says how to fix missing consent' {
        Mock New-GraphGetRequest { throw 'Access is denied to the requested resource.' }

        Get-CIPPAlertCloudPCHealth -TenantFilter 'contoso.com'

        Should -Invoke Write-AlertTrace -Times 0 -Exactly
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Error' -and $message -like "*can't read the Cloud PCs*Refresh the tenant's permissions (CPV)*" }
    }
}
