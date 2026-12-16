function Invoke-ListAccountMonitorStatus {
    <#
    .FUNCTIONALITY
        Entrypoint,AnyTenant
    .ROLE
        Identity.User.Read
    .SYNOPSIS
        Lists whether Account Monitoring is collecting logs from each monitored tenant.
    .DESCRIPTION
        Lists, for one tenant or for every tenant with tenantFilter=AllTenants, the logs Account Monitoring collects: the status (Healthy, Behind, Failed, Disabled due to errors, Paused or Starting), when CIPP last collected them, when they last held new activity, and the last error. Only tenants that are included in the settings are listed, once CIPP has tried to collect from them.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $TenantFilter = $Request.Query.tenantFilter ?? 'AllTenants'

    try {
        $Logs = @{ 'Audit.AzureActiveDirectory' = 'Sign-ins and directory changes'; 'Audit.Exchange' = 'Exchange changes' }
        $Tenants = @{}
        foreach ($Tenant in Get-CIPPAccountMonitorTenant) {
            if ($TenantFilter -eq 'AllTenants' -or $TenantFilter -in $Tenant.defaultDomainName, $Tenant.customerId) { $Tenants[[string]$Tenant.customerId] = $Tenant }
        }
        $Now = [datetime]::UtcNow
        $Table = Get-CIPPTable -TableName 'AccountMonitorFeed'
        $Rows = @(Get-CIPPAzDataTableEntity @Table)
        $Paused = @{}
        foreach ($Row in $Rows) { if ($Row.RowKey -eq 'Paused') { $Paused[[string]$Row.PartitionKey] = $true } }
        $Body = @(foreach ($Row in $Rows) {
                $Tenant = $Tenants[[string]$Row.PartitionKey]
                if (-not $Tenant -or $Row.RowKey -eq 'Paused') { continue }
                $Status = if ($Paused[[string]$Row.PartitionKey]) {
                    'Paused'
                } else {
                    switch ($Row.Status) {
                        'Active' { if ($Row.LastPoll -and ([datetimeoffset]$Row.LastPoll).UtcDateTime -gt $Now.AddMinutes(-15)) { 'Healthy' } else { 'Behind' } }
                        'Failed' { 'Failed' }
                        'Disabled' { 'Disabled due to errors' }
                        default { 'Starting' }
                    }
                }
                [pscustomobject]@{
                    Tenant        = $Tenant.defaultDomainName
                    Logs          = $Logs[[string]$Row.RowKey]
                    Status        = $Status
                    LastCollected = $Row.LastPoll
                    LastActivity  = $Row.LastEventAt
                    Error         = $Row.Error
                }
            })
        $StatusCode = [HttpStatusCode]::OK
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        $Body = @{ Results = "Failed to list the monitoring status: $($ErrorMessage.NormalizedError)" }
        $StatusCode = [HttpStatusCode]::InternalServerError
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = $Body
        })
}
