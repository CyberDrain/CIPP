Function Invoke-ExecAutoSensitivityLabelPolicyMode {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        Security.SensitivityLabel.ReadWrite
    .DESCRIPTION
        Changes whether the auto-labeling policy identified by its GUID is on, in simulation or off, or starts a new simulation of it. Like the Purview portal, a policy is only turned on after a simulation has finished.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $APIName = $Request.Params.CIPPEndpoint
    $Headers = $Request.Headers
    $TenantFilter = $Request.Body.tenantFilter
    # Use the selected policy's GUID so a cached row cannot change a replacement with the same name.
    $Guid = $Request.Body.Guid
    # One of TurnOn, Simulation, StartSimulation or TurnOff.
    $Action = $Request.Body.Action

    $PolicyGuid = [guid]::Empty
    if (-not [guid]::TryParse([string]$Guid, [ref]$PolicyGuid) -or $PolicyGuid -eq [guid]::Empty) {
        Write-LogMessage -Headers $Headers -API $APIName -tenant $TenantFilter -message 'No valid auto-labeling policy GUID was given, so nothing was changed.' -Sev Warning
        return ([HttpResponseContext]@{
                StatusCode = [HttpStatusCode]::BadRequest
                Body       = @{ Results = 'A valid policy GUID is required.' }
            })
    }
    if ($Action -cnotin @('TurnOn', 'Simulation', 'StartSimulation', 'TurnOff')) {
        Write-LogMessage -Headers $Headers -API $APIName -tenant $TenantFilter -message "Unknown auto-labeling policy action '$Action', so nothing was changed." -Sev Warning
        return ([HttpResponseContext]@{
                StatusCode = [HttpStatusCode]::BadRequest
                Body       = @{ Results = 'Action must be TurnOn, Simulation, StartSimulation or TurnOff.' }
            })
    }
    $Identity = $PolicyGuid.ToString()

    try {
        $Policy = New-ExoRequest -tenantid $TenantFilter -cmdlet 'Get-AutoSensitivityLabelPolicy' -cmdParams @{ Identity = $Identity; IncludeTestModeResults = $true } -Compliance -ErrorAction Stop
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        if ("$($_.Exception.Message)" -match 'ManagementObjectNotFoundException') {
            Write-LogMessage -Headers $Headers -API $APIName -tenant $TenantFilter -message "Auto-labeling policy $Identity was not found, so nothing was changed." -Sev Warning -LogData $ErrorMessage
            return ([HttpResponseContext]@{
                    StatusCode = [HttpStatusCode]::NotFound
                    Body       = @{ Results = 'This auto-labeling policy no longer exists in the selected tenant. Refresh the list and try again.' }
                })
        }
        $Result = "Could not read auto-labeling policy $Identity of $TenantFilter, so nothing was changed: $($ErrorMessage.NormalizedError)"
        Write-LogMessage -Headers $Headers -API $APIName -tenant $TenantFilter -message $Result -Sev Error -LogData $ErrorMessage
        return ([HttpResponseContext]@{
                StatusCode = [HttpStatusCode]::InternalServerError
                Body       = @{ Results = $Result }
            })
    }

    $Name = $Policy.Name
    $Refusal = $null
    $CmdParams = @{ Identity = $Identity }
    switch ($Action) {
        'TurnOn' {
            $CmdParams['Mode'] = 'Enable'
            $AllowedFrom = @('TestWithoutNotifications')
            $Success = "Turned on auto-labeling policy '$Name'. Content that matches its rules now gets the label."
            if ($Policy.Mode -eq 'TestWithoutNotifications' -and $Policy.TestModeStatus -ne 'Completed') {
                $Refusal = "Run the simulation first and review its results in Purview. Auto-labeling policy '$Name' has no finished simulation yet."
            }
        }
        'Simulation' {
            $CmdParams['Mode'] = 'TestWithoutNotifications'
            $CmdParams['StartSimulation'] = $true
            $AllowedFrom = @('Enable', 'Disable')
            $Success = "Returned auto-labeling policy '$Name' to simulation and asked Microsoft to start a new one. It no longer labels content; labels already applied stay."
        }
        'StartSimulation' {
            $CmdParams['StartSimulation'] = $true
            $AllowedFrom = @('TestWithoutNotifications')
            $Success = "Asked Microsoft to start a new simulation of auto-labeling policy '$Name'. A finished simulation can take 20 minutes to show here."
        }
        'TurnOff' {
            $CmdParams['Mode'] = 'Disable'
            $AllowedFrom = @('Enable', 'TestWithoutNotifications')
            $Success = "Turned off auto-labeling policy '$Name'. Labels already applied stay on content."
        }
    }
    if (-not $Refusal -and $Policy.Mode -notin $AllowedFrom) {
        $Refusal = switch ($Policy.Mode) {
            'PendingDeletion' { "Auto-labeling policy '$Name' is being deleted, so it cannot be changed." }
            'Enable' { "Auto-labeling policy '$Name' is on, so this action is not available for it." }
            'Disable' { "Auto-labeling policy '$Name' is off, so this action is not available for it." }
            default { "Auto-labeling policy '$Name' is in simulation, so this action is not available for it." }
        }
    }
    if ($Refusal) {
        Write-LogMessage -Headers $Headers -API $APIName -tenant $TenantFilter -message "$Refusal Nothing was changed." -Sev Warning
        return ([HttpResponseContext]@{
                StatusCode = [HttpStatusCode]::BadRequest
                Body       = @{ Results = $Refusal }
            })
    }

    try {
        $null = New-ExoRequest -tenantid $TenantFilter -cmdlet 'Set-AutoSensitivityLabelPolicy' -cmdParams $CmdParams -Compliance -useSystemMailbox $true -ErrorAction Stop
        $Result = $Success
        Write-LogMessage -Headers $Headers -API $APIName -tenant $TenantFilter -message $Result -Sev Info
        $StatusCode = [HttpStatusCode]::OK
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        $Result = "Failed to change auto-labeling policy '$Name': $($ErrorMessage.NormalizedError)"
        Write-LogMessage -Headers $Headers -API $APIName -tenant $TenantFilter -message $Result -Sev Error -LogData $ErrorMessage
        $StatusCode = Get-CippErrorStatusCode -ErrorRecord $_
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = @{ Results = $Result }
        })
}
