Function Invoke-ExecRunBackup {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        CIPP.AppSettings.ReadWrite
    .DESCRIPTION
        Queues a CIPP backup. It runs in the background and appears in the backup list when it finishes.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $APIName = $Request.Params.CIPPEndpoint

    if (@(Test-CIPPAccess -Request $Request -TenantList) -notcontains 'AllTenants') {
        return ([HttpResponseContext]@{
                StatusCode = [HttpStatusCode]::Forbidden
                Body       = [pscustomobject]@{ 'Results' = 'Creating a CIPP backup requires access to all tenants.' }
            })
    }

    try {
        # Only what the logbook reads to name the caller travels with the job.
        $LogHeaders = @{}
        foreach ($Name in 'x-ms-client-principal', 'x-ms-client-principal-idp', 'x-ms-client-principal-name', 'x-forwarded-for') {
            if ($Request.Headers.$Name) { $LogHeaders[$Name] = $Request.Headers.$Name }
        }
        $InstanceId = Start-CIPPOrchestrator -InputObject ([pscustomobject]@{
                OrchestratorName = 'CIPPBackup'
                Batch            = @([pscustomobject]@{ FunctionName = 'ExecRunBackup'; Headers = $LogHeaders })
                AllowCollision   = $false
                SkipLog          = $true
            })
        if ("$InstanceId" -like '*-Skipped') {
            $Result = 'A backup is already running. It appears in the list when it finishes.'
            $StatusCode = [HttpStatusCode]::OK
        } else {
            $Result = 'The backup has started and appears in the list when it finishes. Refresh the list in a few minutes.'
            $StatusCode = [HttpStatusCode]::Accepted
            Write-LogMessage -headers $Request.Headers -API $APIName -message 'Queued a CIPP backup' -Sev 'Info'
        }
    } catch {
        $StatusCode = [HttpStatusCode]::InternalServerError
        $Result = "Failed to start the backup: $($_.Exception.Message)"
        Write-LogMessage -headers $Request.Headers -API $APIName -message 'Failed to queue a CIPP backup' -Sev 'Error' -LogData (Get-CippException -Exception $_)
    }
    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = [pscustomobject]@{ 'Results' = $Result }
        })
}
