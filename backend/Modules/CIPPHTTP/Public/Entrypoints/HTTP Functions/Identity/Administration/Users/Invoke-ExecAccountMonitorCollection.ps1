function Invoke-ExecAccountMonitorCollection {
    <#
    .FUNCTIONALITY
        Entrypoint,AnyTenant
    .ROLE
        Identity.User.ReadWrite
    .SYNOPSIS
        Pauses or resumes Account Monitoring for a tenant, a tenant group or All Tenants, or resets what was learned about a tenant.
    .DESCRIPTION
        Pause stops CIPP collecting logs until it is resumed; settings and flagged accounts are kept. Pausing All Tenants or a tenant group pauses every tenant that uses its settings. Resume starts collection again, also for a tenant that was disabled after repeated errors, and clears the stored error. Collection continues from where it stopped, as far back as Microsoft keeps the logs (7 days). ResetLearning removes the known sign-in locations of every account in one tenant and makes CIPP learn the tenant again.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $APIName = $Request.Params.CIPPEndpoint
    $Headers = $Request.Headers
    # Pause, Resume or ResetLearning
    $Action = [string]$Request.Body.Action
    # Tenant, Group or AllTenants: what EntryId names
    $Type = [string]$Request.Body.Type
    # The tenant's customerId, the tenant group id, or AllTenants
    $EntryId = [string]$Request.Body.EntryId

    if ($Action -notin 'Pause', 'Resume', 'ResetLearning' -or -not $EntryId -or ($Action -eq 'ResetLearning' -and $Type -in 'AllTenants', 'Group')) {
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = @{ Results = 'Action must be Pause, Resume or ResetLearning (a tenant only), and EntryId is required' } })
    }

    $LogTenant = 'Global'
    try {
        if ($Type -in 'AllTenants', 'Group') {
            $InScope = Test-CippTenantInScope -Tenant 'AllTenants'
        } else {
            $InScope = Test-CippTenantInScope -Tenant $EntryId
            $Tenant = (Get-CIPPTenantLookup)[$EntryId]
            if ($InScope -and -not $Tenant) { throw [System.Management.Automation.ItemNotFoundException]::new('This tenant was not found') }
        }
        if (-not $InScope) {
            $Result = "Account Monitoring could not carry out $Action`: access to this tenant or these settings is not allowed"
            Write-LogMessage -headers $Headers -API $APIName -tenant $LogTenant -message $Result -Sev 'Warning'
            return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::Forbidden; Body = @{ Results = $Result } })
        }
        if ($Tenant) {
            $EntryId = [string]$Tenant.customerId
            $LogTenant = [string]$Tenant.defaultDomainName
        }

        if ($Action -eq 'ResetLearning') {
            $Name = $LogTenant
            $Filter = "PartitionKey eq '$($EntryId -replace "'", "''")'"
            $BaselineTable = Get-CIPPTable -TableName 'AccountMonitorBaseline'
            $Known = @(Get-CIPPAzDataTableEntity @BaselineTable -Filter $Filter -Property PartitionKey, RowKey)
            if ($Known.Count -gt 0) { $null = Remove-CIPPAzDataTableEntity @BaselineTable -Entity $Known -Force }
            $FeedTable = Get-CIPPTable -TableName 'AccountMonitorFeed'
            $Learning = Get-CIPPAzDataTableEntity @FeedTable -Filter "$Filter and RowKey eq 'Learning'"
            if ($Learning) { $null = Remove-CIPPAzDataTableEntity @FeedTable -Entity $Learning -Force }
        } elseif ($Type -in 'AllTenants', 'Group') {
            $SettingsTable = Get-CIPPTable -TableName 'Settings'
            $Entry = Get-CIPPAzDataTableEntity @SettingsTable -Filter "PartitionKey eq 'AccountMonitor' and RowKey eq '$($EntryId -replace "'", "''")'"
            if (-not $Entry) { throw [System.Management.Automation.ItemNotFoundException]::new('These settings no longer exist') }
            $Entry | Add-Member -NotePropertyName 'Paused' -NotePropertyValue ($Action -eq 'Pause') -Force
            $null = Add-CIPPAzDataTableEntity @SettingsTable -Entity $Entry -Force
            $Name = [string]$Entry.Label
        } else {
            $Table = Get-CIPPTable -TableName 'AccountMonitorFeed'
            $Name = $LogTenant
            if ($Action -eq 'Pause') {
                $null = Add-CIPPAzDataTableEntity @Table -Entity @{ PartitionKey = $EntryId; RowKey = 'Paused'; PausedAt = [datetime]::UtcNow.ToString('o') } -Force
            } else {
                $Paused = Get-CIPPAzDataTableEntity @Table -Filter "PartitionKey eq '$($EntryId -replace "'", "''")' and RowKey eq 'Paused'"
                if ($Paused) { $null = Remove-CIPPAzDataTableEntity @Table -Entity $Paused -Force }
                # A feed that failed is tried again now instead of waiting out its backoff.
                $CursorTable = Get-CIPPTable -TableName 'AuditLogFeedCursor'
                $Retry = @(foreach ($Row in Get-CIPPAzDataTableEntity @CursorTable -Filter "PartitionKey eq '$($EntryId -replace "'", "''")'") {
                        if ($Row.NextAttemptUtc -or $Row.Attempts) { @{ PartitionKey = $Row.PartitionKey; RowKey = $Row.RowKey; NextAttemptUtc = [datetime]::UtcNow; Attempts = 0 } }
                    })
                if ($Retry.Count -gt 0) { $null = Add-CIPPAzDataTableEntity @CursorTable -Entity $Retry -OperationType UpsertMerge }
            }
        }
        $Result = switch ($Action) {
            'Pause' { "Paused Account Monitoring for $Name. No logs are collected until you resume it." }
            'Resume' { "Resumed Account Monitoring for $Name. CIPP collects logs again within a few minutes." }
            'ResetLearning' { "Reset learning for $Name. The known sign-in locations of $($Known.Count) accounts were removed, and CIPP learns the tenant again within a few minutes." }
        }
        Write-LogMessage -headers $Headers -API $APIName -tenant $LogTenant -message $Result -Sev 'Info'
        $StatusCode = [HttpStatusCode]::OK
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        $Result = "Account Monitoring could not carry out $Action`: $($ErrorMessage.NormalizedError)"
        $StatusCode = Get-CippErrorStatusCode -ErrorRecord $_
        Write-LogMessage -headers $Headers -API $APIName -tenant $LogTenant -message $Result -Sev $(if ($StatusCode -eq [HttpStatusCode]::InternalServerError) { 'Error' } else { 'Warning' }) -LogData $ErrorMessage
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = @{ Results = $Result }
        })
}
