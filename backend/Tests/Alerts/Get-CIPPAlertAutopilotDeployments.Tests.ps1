BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    function New-GraphGetRequest { param($uri, $tenantid) }
    function Get-CippException { param($Exception) }
    function Write-LogMessage { param($message, $API, $tenant, $sev, $LogData) }
    function Write-AlertTrace { param($cmdletName, $tenantFilter, $data) }
    function Test-CIPPStandardLicense { param($StandardName, $TenantFilter, $Preset, [switch]$SkipLog) }

    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/GraphHelper/Get-AlertContentHash.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPAlerts/Public/Alerts/Get-CIPPAlertAutopilotDeployments.ps1')

    function New-Deployment {
        param($Id, $State, $HoursAgo = 1, $Duration, $StartedMinutesAgo, $Upn = 'user@contoso.com', $DeviceSetup = 'success', $AccountSetup = 'success', $Details)
        [PSCustomObject]@{
            id                       = $Id
            eventDateTime            = [datetime]::UtcNow.AddHours(-$HoursAgo).ToString('o')
            deploymentState          = $State
            deviceSetupStatus        = $DeviceSetup
            accountSetupStatus       = $AccountSetup
            deploymentStartDateTime  = if ($null -ne $StartedMinutesAgo) { [datetime]::UtcNow.AddMinutes(-$StartedMinutesAgo).ToString('o') }
            deploymentTotalDuration  = $Duration
            deviceSerialNumber       = "SN-$Id"
            managedDeviceName        = "PC-$Id"
            userPrincipalName        = $Upn
            enrollmentFailureDetails = $Details
        }
    }
}

Describe 'Get-CIPPAlertAutopilotDeployments' {
    BeforeEach {
        Mock Write-LogMessage {}
        Mock Write-AlertTrace {}
        Mock Test-CIPPStandardLicense { $true }
    }

    It 'asks Graph only for deployments started a day before the lookback window' {
        Mock New-GraphGetRequest { @() }
        Get-CIPPAlertAutopilotDeployments -InputValue @{ LookbackHours = 6 } -TenantFilter 'contoso.onmicrosoft.com'
        Should -Invoke New-GraphGetRequest -Times 1 -Exactly -ParameterFilter {
            $Since = [datetime]::ParseExact(($uri -replace '^.*\$filter=eventDateTime ge (\S+?)&.*$', '$1'), 'yyyy-MM-ddTHH:mm:ssZ', $null, 'AdjustToUniversal')
            $Expected = [datetime]::UtcNow.AddHours(-30)
            $uri -like '*$select=id,*' -and $uri -notlike '*$top*' -and [math]::Abs(($Since - $Expected).TotalMinutes) -lt 2
        }
    }

    It 'reports failures in the lookback window only, naming the phase that failed' {
        Mock New-GraphGetRequest { @(
                New-Deployment 'ok' 'success' -Duration 'PT40M'
                New-Deployment 'dev' 'failure' -DeviceSetup 'failure' -Details 'App install timed out'
                New-Deployment 'acct' 'failure' -AccountSetup 'failure'
                New-Deployment 'old' 'failure' -HoursAgo 30
            ) }
        Get-CIPPAlertAutopilotDeployments -TenantFilter 'contoso.onmicrosoft.com'
        Should -Invoke Write-AlertTrace -Times 1 -Exactly -ParameterFilter {
            (@($data.Id) -join ',') -eq 'AutopilotDeployment-dev-Failed,AutopilotDeployment-acct-Failed' -and
            $data[0].Message -like '*PC-dev (serial SN-dev) failed during device setup: App install timed out.*' -and
            $data[1].Message -like '*failed during account setup.*'
        }
    }

    It 'reports finished and still-running deployments over the limit when one is set' {
        Mock New-GraphGetRequest { @(
                New-Deployment 'fast' 'success' -Duration 'PT40M'
                New-Deployment 'slow' 'success' -Duration 'PT1H35M12S'
                New-Deployment 'stuck' 'inProgress' -StartedMinutesAgo 120
                New-Deployment 'running' 'inProgress' -StartedMinutesAgo 10
            ) }
        Get-CIPPAlertAutopilotDeployments -TenantFilter 'contoso.onmicrosoft.com' -InputValue ([pscustomobject]@{ MaxDurationMinutes = 60 })
        Should -Invoke Write-AlertTrace -Times 1 -Exactly -ParameterFilter {
            (@($data.Id) -join ',') -eq 'AutopilotDeployment-slow-TooLong,AutopilotDeployment-stuck-TooLong' -and
            $data[0].Message -like '*took 95 minutes, longer than the 60 minute limit*' -and
            $data[1].Message -like '*has been running for 120 minutes*'
        }
    }

    It 'keeps reporting a deployment that is still running after it started before the lookback window' {
        Mock New-GraphGetRequest { New-Deployment 'stuck' 'inProgress' -HoursAgo 2 -StartedMinutesAgo 120 }
        Get-CIPPAlertAutopilotDeployments -TenantFilter 'contoso.onmicrosoft.com' -InputValue ([pscustomobject]@{ LookbackHours = 1; MaxDurationMinutes = 90 })
        Should -Invoke Write-AlertTrace -Times 1 -Exactly -ParameterFilter { (@($data.Id) -join ',') -eq 'AutopilotDeployment-stuck-TooLong' }
    }

    It 'judges a long deployment by when it ended, not when it started' {
        Mock New-GraphGetRequest {
            # Shaped like a real pre-provisioning failure: started 30 hours ago, ended 3 hours later, no failure text
            $Deployment = New-Deployment 'long' 'failure' -HoursAgo 30 -DeviceSetup 'failure' -Upn '' -Details ''
            $Deployment | Add-Member -NotePropertyName deploymentEndDateTime -NotePropertyValue ([datetime]::UtcNow.AddHours(-27).ToString('o'))
            $Deployment
            New-Deployment 'stale' 'failure' -HoursAgo 30
        }
        Get-CIPPAlertAutopilotDeployments -TenantFilter 'contoso.onmicrosoft.com' -InputValue ([pscustomobject]@{ LookbackHours = 28 })
        Should -Invoke Write-AlertTrace -Times 1 -Exactly -ParameterFilter {
            (@($data.Id) -join ',') -eq 'AutopilotDeployment-long-Failed' -and
            $data[0].Message -like '*failed during device setup. Check it*'
        }
    }

    It 'ignores duration when no limit is set, and honours a custom lookback' {
        Mock New-GraphGetRequest { @(
                New-Deployment 'slow' 'success' -Duration 'PT3H'
                New-Deployment 'older' 'failure' -HoursAgo 30
            ) }
        Get-CIPPAlertAutopilotDeployments -TenantFilter 'contoso.onmicrosoft.com' -InputValue ([pscustomobject]@{ LookbackHours = 48 })
        Should -Invoke Write-AlertTrace -Times 1 -Exactly -ParameterFilter { (@($data.Id) -join ',') -eq 'AutopilotDeployment-older-Failed' }
    }

    It 'keeps two deployments by the same user as separate alert items' {
        $script:Captured = $null
        Mock Write-AlertTrace { param($cmdletName, $tenantFilter, $data) $script:Captured = @($data) }
        Mock New-GraphGetRequest { @(
                New-Deployment 'a' 'failure'
                New-Deployment 'b' 'failure'
            ) }
        Get-CIPPAlertAutopilotDeployments -TenantFilter 'contoso.onmicrosoft.com'
        $Hashes = @($script:Captured | ForEach-Object { (Get-AlertContentHash -AlertItem $_).ContentHash })
        $Hashes.Count | Should -Be 2
        $Hashes[0] | Should -Not -Be $Hashes[1]
    }

    It 'gives a deployment that was running long and then failed a new alert item' {
        $script:Captured = $null
        Mock Write-AlertTrace { param($cmdletName, $tenantFilter, $data) $script:Captured = @($data) }
        Mock New-GraphGetRequest { New-Deployment 'x' 'inProgress' -StartedMinutesAgo 120 }
        Get-CIPPAlertAutopilotDeployments -TenantFilter 'contoso.onmicrosoft.com' -InputValue ([pscustomobject]@{ MaxDurationMinutes = 60 })
        $Stuck = (Get-AlertContentHash -AlertItem $script:Captured[0]).ContentHash

        Mock New-GraphGetRequest { New-Deployment 'x' 'failure' -Duration 'PT4H' }
        Get-CIPPAlertAutopilotDeployments -TenantFilter 'contoso.onmicrosoft.com' -InputValue ([pscustomobject]@{ MaxDurationMinutes = 60 })
        $script:Captured[0].Id | Should -Be 'AutopilotDeployment-x-Failed'
        (Get-AlertContentHash -AlertItem $script:Captured[0]).ContentHash | Should -Not -Be $Stuck
    }

    It 'reports an empty result when nothing failed' {
        Mock New-GraphGetRequest { New-Deployment 'ok' 'success' -Duration 'PT20M' }
        Get-CIPPAlertAutopilotDeployments -TenantFilter 'contoso.onmicrosoft.com'
        Should -Invoke Write-AlertTrace -Times 1 -Exactly -ParameterFilter { -not $data }
    }

    It 'does not resolve open alerts when Graph fails' {
        Mock New-GraphGetRequest { throw 'Forbidden' }
        Get-CIPPAlertAutopilotDeployments -TenantFilter 'contoso.onmicrosoft.com'
        Should -Invoke Write-AlertTrace -Times 0 -Exactly
        Should -Invoke Write-LogMessage -Times 1 -Exactly
    }

    It 'skips tenants without an Intune license' {
        Mock Test-CIPPStandardLicense { $false }
        Mock New-GraphGetRequest {}
        Get-CIPPAlertAutopilotDeployments -TenantFilter 'contoso.onmicrosoft.com'
        Should -Invoke New-GraphGetRequest -Times 0 -Exactly
        Should -Invoke Write-AlertTrace -Times 0 -Exactly
    }
}
