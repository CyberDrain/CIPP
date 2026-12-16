function Invoke-ExecAccountMonitorCollection {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        Identity.User.ReadWrite
    .SYNOPSIS
        Pauses or resumes Account Monitoring for one tenant.
    .DESCRIPTION
        Pause stops CIPP collecting the tenant's logs until it is resumed; the tenant stays included in the settings and its flagged accounts are kept. Resume starts collection again, also for a tenant that was disabled after repeated errors, and clears the stored error. Collection continues from where it stopped, as far back as Microsoft keeps the logs (7 days).
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $APIName = $Request.Params.CIPPEndpoint
    $Headers = $Request.Headers
    $TenantFilter = $Request.Body.tenantFilter
    # Pause or Resume
    $Action = [string]$Request.Body.Action

    if ($Action -notin 'Pause', 'Resume') {
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = @{ Results = 'Action must be Pause or Resume' } })
    }

    try {
        $Table = Get-CIPPTable -TableName 'AccountMonitorFeed'
        $CustomerId = (Get-CIPPTenantPartitionKey -TenantFilter $TenantFilter).Primary
        $Filter = "PartitionKey eq '$($CustomerId -replace "'", "''")'"
        if ($Action -eq 'Pause') {
            $null = Add-CIPPAzDataTableEntity @Table -Entity @{ PartitionKey = $CustomerId; RowKey = 'Paused'; PausedAt = [datetime]::UtcNow.ToString('o') } -Force
            $Result = "Paused Account Monitoring for $TenantFilter. No logs are collected for this tenant until you resume it."
        } else {
            foreach ($Row in Get-CIPPAzDataTableEntity @Table -Filter $Filter) {
                if ($Row.RowKey -eq 'Paused') {
                    $null = Remove-CIPPAzDataTableEntity @Table -Entity $Row -Force
                } elseif ($Row.Status -in 'Failed', 'Disabled') {
                    $null = Add-CIPPAzDataTableEntity @Table -Entity @{
                        PartitionKey = $CustomerId
                        RowKey       = $Row.RowKey
                        Status       = 'Stopped'
                        Subscribed   = $Row.Subscribed -eq $true
                        HighWater    = [string]$Row.HighWater
                        Recent       = if ($Row.Recent) { [string]$Row.Recent } else { '[]' }
                        LastPoll     = [string]$Row.LastPoll
                        LastEventAt  = [string]$Row.LastEventAt
                    } -Force
                }
            }
            $Result = "Resumed Account Monitoring for $TenantFilter. CIPP collects its logs again within a few minutes."
        }
        Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message $Result -Sev 'Info'
        $StatusCode = [HttpStatusCode]::OK
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        $Result = "Could not $($Action.ToLower()) Account Monitoring for $TenantFilter`: $($ErrorMessage.NormalizedError)"
        Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message $Result -Sev 'Error' -LogData $ErrorMessage
        $StatusCode = [HttpStatusCode]::InternalServerError
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = @{ Results = $Result }
        })
}
