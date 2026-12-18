# Pester tests for Set-CIPPDBCacheIntuneRemoteAssistanceSettings
# The Remote Help settings singleton is cached as one row, only for tenants with Intune AND Remote Help.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    function Test-CIPPStandardLicense { param($StandardName, $TenantFilter, $Preset, $RequiredCapabilities, [switch]$SkipLog) }
    function New-GraphGetRequest { param($uri, $tenantid) }
    function Add-CIPPDbItem { param($TenantFilter, $Type, $Data, [switch]$AddCount, [switch]$ClearOnEmpty) }
    function Write-LogMessage { param($API, $tenant, $message, $sev, $LogData) }

    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Get-CIPPDBCacheSchedule.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPDB/Public/DBCache/Set-CIPPDBCacheIntuneRemoteAssistanceSettings.ps1')
}

Describe 'Set-CIPPDBCacheIntuneRemoteAssistanceSettings' {
    BeforeEach {
        Mock Write-LogMessage { }
        Mock Add-CIPPDbItem { }
        Mock Test-CIPPStandardLicense { $true }
        Mock New-GraphGetRequest {
            [pscustomobject]@{ id = 'remoteAssistanceSettings'; remoteAssistanceState = 'enabled'; allowSessionsToUnenrolledDevices = $false; blockChat = $true }
        }
    }

    It 'caches the settings object as one row' {
        Set-CIPPDBCacheIntuneRemoteAssistanceSettings -TenantFilter 'contoso.com'

        Should -Invoke New-GraphGetRequest -Times 1 -Exactly -ParameterFilter {
            $tenantid -eq 'contoso.com' -and $uri -ceq 'https://graph.microsoft.com/beta/deviceManagement/remoteAssistanceSettings'
        }
        Should -Invoke Add-CIPPDbItem -Times 1 -Exactly -ParameterFilter {
            $TenantFilter -eq 'contoso.com' -and $Type -ceq 'IntuneRemoteAssistanceSettings' -and $AddCount -and -not $ClearOnEmpty -and
            @($Data).Count -eq 1 -and $Data[0].remoteAssistanceState -ceq 'enabled' -and $Data[0].blockChat -eq $true
        }
    }

    It 'records an empty set without reading Graph when the tenant lacks <Missing>' -ForEach @(
        @{ Missing = 'Intune'; Intune = $false; RemoteHelp = $true }
        @{ Missing = 'Remote Help'; Intune = $true; RemoteHelp = $false }
    ) {
        Mock Test-CIPPStandardLicense { if ($Preset) { $Intune } else { $RemoteHelp } }

        Set-CIPPDBCacheIntuneRemoteAssistanceSettings -TenantFilter 'contoso.com'

        Should -Invoke New-GraphGetRequest -Times 0 -Exactly
        Should -Invoke Add-CIPPDbItem -Times 1 -Exactly -ParameterFilter {
            $Type -ceq 'IntuneRemoteAssistanceSettings' -and $ClearOnEmpty -and @($Data).Count -eq 0
        }
    }

    It 'asks for the Remote Help service plan by name' {
        Set-CIPPDBCacheIntuneRemoteAssistanceSettings -TenantFilter 'contoso.com'

        Should -Invoke Test-CIPPStandardLicense -Times 1 -Exactly -ParameterFilter { $Preset -eq 'Intune' }
        Should -Invoke Test-CIPPStandardLicense -Times 1 -Exactly -ParameterFilter { $RequiredCapabilities -ceq 'REMOTE_HELP' -and -not $Preset }
    }

    It 'writes nothing when Graph fails' {
        Mock New-GraphGetRequest { throw 'boom' }

        Set-CIPPDBCacheIntuneRemoteAssistanceSettings -TenantFilter 'contoso.com'

        Should -Invoke Add-CIPPDbItem -Times 0 -Exactly
    }

    It 'is collected with the Intune group' {
        (Get-CIPPDBCacheSchedule).Intune.Types | Should -Contain 'IntuneRemoteAssistanceSettings'
    }
}
