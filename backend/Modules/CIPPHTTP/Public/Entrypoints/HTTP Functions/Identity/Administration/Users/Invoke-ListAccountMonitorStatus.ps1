function Invoke-ListAccountMonitorStatus {
    <#
    .FUNCTIONALITY
        Entrypoint,AnyTenant
    .ROLE
        Identity.User.Read
    .SYNOPSIS
        Lists the tenants Account Monitoring covers, with their health and settings.
    .DESCRIPTION
        Lists one row per monitored tenant, for one tenant or for every tenant with tenantFilter=AllTenants: whether its settings are its own or come from a tenant group or All Tenants, how many of its two logs are healthy, the status of the Active Directory and Exchange logs, whether CIPP is still learning the tenant's sign-in history, and the settings that apply. With AllTenants it also lists the All Tenants and tenant group entries themselves.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $TenantFilter = $Request.Query.tenantFilter ?? 'AllTenants'

    try {
        $Rules = [System.IO.File]::ReadAllText((Join-Path $env:CIPPRootPath 'Config\AccountMonitorRules.json')) | ConvertFrom-Json
        $Now = [datetime]::UtcNow
        $FeedTable = Get-CIPPTable -TableName 'AccountMonitorFeed'
        $State = @{}
        foreach ($Row in Get-CIPPAzDataTableEntity @FeedTable) {
            if (-not $State[[string]$Row.PartitionKey]) { $State[[string]$Row.PartitionKey] = @{} }
            $State[[string]$Row.PartitionKey][[string]$Row.RowKey] = $Row
        }

        # Where each log is read up to comes from the audit log feed, which collects for Account Monitoring as well.
        $FeedState = @{}
        $CursorTable = Get-CIPPTable -TableName 'AuditLogFeedCursor'
        foreach ($Row in Get-CIPPAzDataTableEntity @CursorTable) {
            if (-not $FeedState[[string]$Row.PartitionKey]) { $FeedState[[string]$Row.PartitionKey] = @{} }
            $FeedState[[string]$Row.PartitionKey][[string]$Row.RowKey] = $Row
        }

        $Healthy = @{}
        $Tenants = foreach ($Covered in Get-CIPPAccountMonitorTenant) {
            $Entry = $Covered.Settings
            if ($TenantFilter -ne 'AllTenants' -and $TenantFilter -notin $Covered.Tenant.defaultDomainName, $Covered.Tenant.customerId) { continue }
            $Rows = $State[[string]$Covered.Tenant.customerId] ?? @{}
            $Paused = [bool]$Rows['Paused'] -or $Entry.Paused -eq $true
            $Feeds = @{}
            $Cursors = $FeedState[[string]$Covered.Tenant.customerId] ?? @{}
            foreach ($Log in 'Audit.AzureActiveDirectory', 'Audit.Exchange') {
                $Cursor = $Cursors[$Log]
                if ($Cursor) {
                    $Feeds[$Log] = [pscustomobject]@{
                        Status = if ($Cursor.LastErrorCode) { 'Failed' } elseif ($Cursor.LastSuccessUtc) { 'Active' }
                        LastPoll = $Cursor.LastSuccessUtc; LastEventAt = $Cursor.LastEventUtc; Error = $Cursor.LastError
                    }
                }
            }
            $Logs = foreach ($Log in 'Audit.AzureActiveDirectory', 'Audit.Exchange') {
                switch ($Feeds[$Log].Status) {
                    'Active' { if ($Feeds[$Log].LastPoll -and ([datetimeoffset]$Feeds[$Log].LastPoll).UtcDateTime -gt $Now.AddMinutes(-15)) { 'Healthy' } else { 'Behind' } }
                    'Failed' { 'Failed' }
                    default { 'Starting' }
                }
            }
            $Good = @($Logs).Where({ $_ -eq 'Healthy' }).Count
            $Health = if ($Covered.Source -eq 'Conflict') { 'Conflict' } elseif ($Paused) { 'Paused' } elseif ($Good -eq 2) { '2 healthy' } else { "$Good/2 healthy" }
            if ($Entry -and $Covered.Source -ne 'Tenant') {
                if (-not $Healthy[[string]$Entry.RowKey]) { $Healthy[[string]$Entry.RowKey] = @{ Good = 0; Total = 0 } }
                $Healthy[[string]$Entry.RowKey].Total++
                if ($Health -eq '2 healthy') { $Healthy[[string]$Entry.RowKey].Good++ }
            }
            [pscustomobject]@{
                Name                 = switch ($Covered.Source) {
                    'Tenant' { $Covered.Tenant.displayName }
                    'Group' { "$($Covered.Tenant.displayName) (via $($Entry.Label))" }
                    'AllTenants' { "$($Covered.Tenant.displayName) (via All Tenants)" }
                    'Conflict' { "$($Covered.Tenant.displayName) (conflict)" }
                }
                Tenant               = $Covered.Tenant.defaultDomainName
                Type                 = 'Tenant'
                Source               = $Covered.Source
                EntryId              = [string]$Covered.Tenant.customerId
                Health               = $Health
                TenantPaused         = [bool]$Rows['Paused']
                ActiveDirectory      = $Logs[0]
                Exchange             = $Logs[1]
                Learning             = if ($Rows['Learning'].Status -eq 'Learned') { 'Learned' } else { 'Learning' }
                LearningStarted      = $Rows['Learning'].StartedAt
                LearningCompleted    = $Rows['Learning'].CompletedAt
                LearnedAccounts      = $Rows['Learning'].Accounts
                LearningError        = $Rows['Learning'].Error
                LastCollected        = $Feeds['Audit.AzureActiveDirectory'].LastPoll
                LastActivity         = $Feeds['Audit.AzureActiveDirectory'].LastEventAt
                ActiveDirectoryError = $Feeds['Audit.AzureActiveDirectory'].Error
                ExchangeError        = $Feeds['Audit.Exchange'].Error
                Conflict             = if ($Covered.Source -eq 'Conflict') { "This tenant is in more than one tenant group with settings: $($Covered.Groups -join ', '). It is not monitored until you give it its own settings." }
                Settings             = $Entry
            }
        }

        $EntryRows = if ($TenantFilter -eq 'AllTenants') {
            $SettingsTable = Get-CIPPTable -TableName 'Settings'
            foreach ($Entry in Get-CIPPAzDataTableEntity @SettingsTable -Filter "PartitionKey eq 'AccountMonitor'") {
                if ($Entry.Type -notin 'AllTenants', 'Group') { continue }
                $Count = $Healthy[[string]$Entry.RowKey]
                [pscustomobject]@{
                    Name     = if ($Entry.Type -eq 'AllTenants') { 'All Tenants' } else { "$($Entry.Label) (tenant group)" }
                    Tenant   = 'AllTenants'
                    Type     = $Entry.Type
                    Source   = $Entry.Type
                    EntryId  = [string]$Entry.RowKey
                    Health   = if ($Entry.Paused -eq $true) { 'Paused' } else { "$([int]$Count.Good) of $([int]$Count.Total) tenants healthy" }
                    Settings = $Entry
                }
            }
        }

        $Body = @(foreach ($Row in @($EntryRows) + @($Tenants)) {
                if (-not $Row) { continue }
                $Entry = $Row.Settings
                $Off = @(if ($Entry.DisabledRules) { $Entry.DisabledRules | ConvertFrom-Json })
                $Row | Add-Member -NotePropertyMembers @{
                    CaseLevel         = [string]$Entry.CaseLevel
                    RemediateLevel    = [string]$Entry.RemediateLevel
                    ProtectedAccounts = @(if ($Entry.ProtectedAccounts) { $Entry.ProtectedAccounts | ConvertFrom-Json })
                    IgnoredAccounts   = @(if ($Entry.IgnoredAccounts) { $Entry.IgnoredAccounts | ConvertFrom-Json })
                    AlertDestinations = @(if ($Entry.AlertDestinations) { $Entry.AlertDestinations | ConvertFrom-Json })
                    AlertWhenBehind   = $Entry.AlertWhenBehind -eq $true
                    AlertOnAnyFlag    = $Entry.AlertOnAnyFlag -eq $true
                    DisabledRules     = $Off
                    RulesSwitchedOff  = @(foreach ($Rule in $Off) { [string]$Rules.labels.$Rule })
                } -Force
                $Row.PSObject.Properties.Remove('Settings')
                $Row
            })
        $StatusCode = [HttpStatusCode]::OK
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        $Body = @{ Results = "Failed to list the monitored tenants: $($ErrorMessage.NormalizedError)" }
        $StatusCode = [HttpStatusCode]::InternalServerError
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = $Body
        })
}
