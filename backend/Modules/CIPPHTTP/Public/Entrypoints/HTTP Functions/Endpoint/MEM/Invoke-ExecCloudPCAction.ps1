function Invoke-ExecCloudPCAction {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        Endpoint.MEM.ReadWrite
    .SYNOPSIS
        Runs a Windows 365 action on a Cloud PC.
    .DESCRIPTION
        Restarts, renames, troubleshoots, restores, reprovisions or takes a restore point of a Windows 365 Cloud PC, or ends its grace period so it is deprovisioned now.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $APIName = $Request.Params.CIPPEndpoint
    $Headers = $Request.Headers
    $TenantFilter = $Request.Body.tenantFilter
    # The Cloud PC id from the Windows 365 list, not the Intune device id
    $CloudPCId = [string]$Request.Body.ID
    $Action = [string]$Request.Body.Action
    # The Cloud PC's name, used in results and logs
    $Name = $Request.Body.Name ?? $CloudPCId

    if (-not (Test-IsGuid -String $CloudPCId)) {
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = @{ Results = 'ID must be the Cloud PC id.' } })
    }

    $Body = '{}'
    switch ($Action) {
        'reboot' { $Verb = 'restart'; $Done = "Restarting $Name." }
        'troubleshoot' { $Verb = 'check the connection of'; $Done = "Checking the connection of $Name. The result shows in a few minutes." }
        'endGracePeriod' { $Verb = 'end the grace period of'; $Done = "Ended the grace period of $Name. It is being deprovisioned." }
        'reprovision' { $Verb = 'reprovision'; $Done = "Reprovisioning $Name with a fresh Cloud PC." }
        'createSnapshot' { $Verb = 'create a restore point of'; $Done = "Creating a restore point of $Name." }
        'rename' {
            $DisplayName = [string]$Request.Body.displayName
            if ([string]::IsNullOrWhiteSpace($DisplayName) -or $DisplayName.Length -gt 64) {
                return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = @{ Results = 'Enter a new name of up to 64 characters.' } })
            }
            $Verb = 'rename'
            # The name reaches Windows 365 as typed, so %tokens% are not replaced
            $Body = (ConvertTo-Json -Compress -InputObject @{ displayName = $DisplayName }).Replace('%', '\u0025')
            $Done = "Renamed $Name to $DisplayName."
        }
        'restore' {
            # Restore point picked in the dialog, from the Cloud PC's retrieveSnapshots list
            $SnapshotId = [string]($Request.Body.snapshot.value ?? $Request.Body.snapshot)
            if ($SnapshotId -notmatch '^[\w-]+$') {
                return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = @{ Results = 'Pick a restore point.' } })
            }
            $Verb = 'restore'
            $Body = ConvertTo-Json -Compress -InputObject @{ cloudPcSnapshotId = $SnapshotId }
            $Done = "Restoring $Name to the restore point from $($Request.Body.snapshot.label ?? $SnapshotId)."
        }
        default {
            return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = @{ Results = "Action '$Action' is not supported. Use reboot, rename, troubleshoot, restore, reprovision, createSnapshot or endGracePeriod." } })
        }
    }

    try {
        $null = New-GraphPOSTRequest -uri "https://graph.microsoft.com/beta/deviceManagement/virtualEndpoint/cloudPCs/$CloudPCId/$Action" -tenantid $TenantFilter -type POST -body $Body
        Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message $Done -Sev 'Info'
        $Result = $Done
        $StatusCode = [HttpStatusCode]::OK
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        # Windows 365 runs one action at a time on a Cloud PC and refuses the next until it finishes
        $Reason = $ErrorMessage.NormalizedError
        # Windows 365 runs one action at a time on a Cloud PC and refuses the next until it finishes
        $Busy = $Reason -match 'current state conflicts'
        $Result = if ($Busy) {
            "$Name is still busy with another action. Try again when it has finished."
        } elseif ($Reason -match 'does not exist|not found') {
            if ($Action -eq 'restore') { 'That restore point no longer exists. Pick another one.' } else { "$Name no longer exists in Windows 365." }
        } elseif ($Reason -match 'Access is denied') {
            "CIPP can't manage this tenant's Cloud PCs yet. Refresh the tenant's permissions (CPV), then try again."
        } else {
            "Could not $Verb $Name`: $Reason"
        }
        $StatusCode = if ($Busy) { [HttpStatusCode]::BadRequest } else { Get-CippErrorStatusCode -ErrorRecord $_ }
        Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message $Result -Sev ([int]$StatusCode -ge 500 ? 'Error' : 'Warning') -LogData $ErrorMessage
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = @{ Results = $Result }
        })
}
