function Get-CIPPAlertAutopilotDeployments {
    <#
    .FUNCTIONALITY
        Entrypoint
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $false)]
        [Alias('input')]
        $InputValue,
        $TenantFilter
    )
    if (-not (Test-CIPPStandardLicense -StandardName 'AutopilotDeployments' -TenantFilter $TenantFilter -Preset Intune -SkipLog)) { return }
    try {
        $LookbackHours = 0
        if (-not [int]::TryParse("$($InputValue.LookbackHours)", [ref]$LookbackHours) -or $LookbackHours -le 0) { $LookbackHours = 24 }
        $MaxMinutes = 0
        if (-not [int]::TryParse("$($InputValue.MaxDurationMinutes)", [ref]$MaxMinutes) -or $MaxMinutes -lt 0) { $MaxMinutes = 0 }
        $Now = [datetime]::UtcNow
        $Cutoff = $Now.AddHours(-$LookbackHours)

        # The filter is on start time, so it reaches back a day further for deployments that ended inside the window.
        $Since = $Cutoff.AddDays(-1).ToString('yyyy-MM-ddTHH:mm:ssZ')
        $Deployments = New-GraphGetRequest -uri "https://graph.microsoft.com/beta/deviceManagement/autopilotEvents?`$filter=eventDateTime ge $Since&`$select=id,eventDateTime,deploymentState,deviceSetupStatus,accountSetupStatus,deploymentStartDateTime,deploymentEndDateTime,enrollmentStartDateTime,deploymentTotalDuration,deviceSerialNumber,managedDeviceName,userPrincipalName,windowsAutopilotDeploymentProfileDisplayName,enrollmentFailureDetails" -tenantid $TenantFilter
        $AlertData = foreach ($Deployment in $Deployments) {
            # eventDateTime is when the deployment started; one that ran for hours is judged by when it ended,
            # and one still running is current however long ago it started
            $LastSeen = if ($Deployment.deploymentState -eq 'inProgress') { $Now } elseif ($Deployment.eventDateTime) { ([datetime]$Deployment.eventDateTime).ToUniversalTime() }
            if ($Deployment.deploymentEndDateTime) {
                $Ended = ([datetime]$Deployment.deploymentEndDateTime).ToUniversalTime()
                if (-not $LastSeen -or $Ended -gt $LastSeen) { $LastSeen = $Ended }
            }
            if (-not $LastSeen -or $LastSeen -lt $Cutoff) { continue }

            $Failed = $Deployment.deploymentState -eq 'failure'
            $Duration = $null
            if ($Deployment.deploymentState -eq 'inProgress') {
                $Started = $Deployment.deploymentStartDateTime ?? $Deployment.enrollmentStartDateTime
                if ($Started) { $Duration = $Now - ([datetime]$Started).ToUniversalTime() }
            } elseif ($Deployment.deploymentTotalDuration) {
                try { $Duration = [System.Xml.XmlConvert]::ToTimeSpan([string]$Deployment.deploymentTotalDuration) } catch { $Duration = $null }
            }
            $TooLong = $MaxMinutes -gt 0 -and $Duration -and $Duration.TotalMinutes -gt $MaxMinutes
            if (-not $Failed -and -not $TooLong) { continue }

            $Device = $Deployment.managedDeviceName ?? $Deployment.deviceSerialNumber
            $Reason = if ($Failed) {
                $Phase = if ($Deployment.deviceSetupStatus -eq 'failure') { ' during device setup' } elseif ($Deployment.accountSetupStatus -eq 'failure') { ' during account setup' }
                'failed{0}{1}' -f $Phase, $(if ($Deployment.enrollmentFailureDetails) { ": $($Deployment.enrollmentFailureDetails)" })
            } elseif ($Deployment.deploymentState -eq 'inProgress') {
                'has been running for {0} minutes, longer than the {1} minute limit' -f [int]$Duration.TotalMinutes, $MaxMinutes
            } else {
                'took {0} minutes, longer than the {1} minute limit' -f [int]$Duration.TotalMinutes, $MaxMinutes
            }

            [PSCustomObject]@{
                # The state is part of the key, so a deployment reported as running long notifies again when it fails
                Id              = 'AutopilotDeployment-{0}-{1}' -f $Deployment.id, $(if ($Failed) { 'Failed' } else { 'TooLong' })
                Message         = 'Autopilot deployment of {0} (serial {1}) {2}. Check it in Intune under Devices > Monitor > Autopilot deployments.' -f $Device, $Deployment.deviceSerialNumber, $Reason
                DeviceName      = $Deployment.managedDeviceName
                SerialNumber    = $Deployment.deviceSerialNumber
                # Not UserPrincipalName: the alert key would then merge every deployment one user ran
                User            = $Deployment.userPrincipalName
                DeploymentState = $Deployment.deploymentState
                DurationMinutes = if ($Duration) { [int]$Duration.TotalMinutes }
                Profile         = $Deployment.windowsAutopilotDeploymentProfileDisplayName
                FailureDetails  = $Deployment.enrollmentFailureDetails
                EventDateTime   = $Deployment.eventDateTime
                Tenant          = $TenantFilter
            }
        }
        Write-AlertTrace -cmdletName $MyInvocation.MyCommand -tenantFilter $TenantFilter -data $AlertData
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        Write-LogMessage -API 'Alerts' -tenant $TenantFilter -message "Failed to check Autopilot deployments for $($TenantFilter): $($ErrorMessage.NormalizedError)" -sev Error -LogData $ErrorMessage
    }
}
