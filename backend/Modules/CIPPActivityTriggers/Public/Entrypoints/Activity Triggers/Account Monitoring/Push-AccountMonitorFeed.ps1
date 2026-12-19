function Push-AccountMonitorFeed {
    <#
        .FUNCTIONALITY
        Entrypoint
        .SYNOPSIS
        Collects the Office 365 Management Activity logs for one tenant and runs the Account Monitoring rules.
        .DESCRIPTION
        Content stays listed for $OverlapMinutes after the mark has passed it, and the ids processed in that
        overlap are kept on the row, so late content is picked up and nothing is processed twice.
    #>
    param($Item)

    $OverlapMinutes = 15
    $DisableAfterErrors = 10

    $CustomerId = [string]$Item.customerId
    $TenantFilter = [string]$Item.TenantFilter
    $Hits = [System.Collections.Generic.List[object]]::new()
    $Table = Get-CIPPTable -TableName 'AccountMonitorFeed'
    $State = @{}
    foreach ($Row in Get-CIPPAzDataTableEntity @Table -Filter "PartitionKey eq '$CustomerId'") { $State[[string]$Row.RowKey] = $Row }
    # its own row, so a poll that is already running cannot write the pause away
    if ($State['Paused']) { return }

    # read the tenant's sign-in history once; tried again an hour after a failure or a run that never finished
    $Learning = $State['Learning']
    if ($Learning.Status -ne 'Learned' -and (-not $Learning.StartedAt -or ([datetimeoffset]$Learning.StartedAt).UtcDateTime -lt [datetime]::UtcNow.AddHours(-$(if ($Learning.Status -eq 'Failed') { 1 } else { 12 })))) {
        $null = Add-CIPPAzDataTableEntity @Table -Entity @{ PartitionKey = $CustomerId; RowKey = 'Learning'; Status = 'Learning'; StartedAt = [datetime]::UtcNow.ToString('o') } -Force
        $null = Start-CIPPOrchestrator -InputObject ([pscustomobject]@{
                OrchestratorName = "AccountMonitorLearn_$CustomerId"
                Batch            = @([pscustomobject]@{ FunctionName = 'AccountMonitorLearn'; customerId = $CustomerId; TenantFilter = $TenantFilter })
                SkipLog          = $true
            })
    }

    foreach ($ContentType in $Item.ContentTypes) {
        $Scope = 'https://manage.office.com/.default'
        $BaseUri = "https://manage.office.com/api/v1.0/$CustomerId/activity/feed/subscriptions"
        $Query = "contentType=$ContentType&PublisherIdentifier=$($env:TenantID)"
        $Now = [datetime]::UtcNow
        $Feed = $State[$ContentType]

        if ($Feed.Status -eq 'Disabled') { continue }
        $HighWater = if ($Feed.HighWater) { [string]$Feed.HighWater } else { $Now.ToString('o') }

        try {
            if ($Feed.Subscribed -ne $true) {
                try {
                    $null = New-GraphPOSTRequest -uri "$BaseUri/start?$Query" -tenantid $TenantFilter -scope $Scope -body '{}'
                    Write-LogMessage -API 'AccountMonitor' -tenant $TenantFilter -message "Started collecting $ContentType logs for Account Monitoring" -sev Info
                } catch {
                    # AF20024: the subscription is already enabled
                    if ($_.Exception.Message -notmatch 'AF20024|already enabled') { throw }
                }
                $null = Add-CIPPAzDataTableEntity @Table -Entity @{ PartitionKey = $CustomerId; RowKey = $ContentType; Status = 'Active'; Subscribed = $true; HighWater = $HighWater; Recent = '[]'; LastPoll = $Now.ToString('o'); LastEventAt = [string]$Feed.LastEventAt } -Force
                continue
            }

            $Start = ([datetimeoffset]$HighWater).UtcDateTime.AddMinutes(-$OverlapMinutes)
            # The API keeps content for 7 days and refuses an older start
            $Oldest = $Now.AddDays(-7).AddMinutes(5)
            if ($Start -lt $Oldest) {
                Write-LogMessage -API 'AccountMonitor' -tenant $TenantFilter -message "The $ContentType logs were not collected for more than 7 days. Events before $($Oldest.ToString('u')) are no longer available and were not checked." -sev Warning
                $Start = $Oldest
            }
            $End = $Start.AddHours(24)
            if ($End -gt $Now) { $End = $Now }

            try {
                $Listing = @(New-GraphGetRequest -uri "$BaseUri/content?$Query&startTime=$($Start.ToString('yyyy-MM-ddTHH:mm:ss'))&endTime=$($End.ToString('yyyy-MM-ddTHH:mm:ss'))" -tenantid $TenantFilter -scope $Scope -IncludeResponseHeaders)
            } catch {
                # AF20022: the subscription no longer exists, so the next poll starts it again
                if ($_.Exception.Message -notmatch 'AF20022') { throw }
                $null = Add-CIPPAzDataTableEntity @Table -Entity @{ PartitionKey = $CustomerId; RowKey = $ContentType; Status = 'Stopped'; Subscribed = $false; HighWater = $HighWater; Recent = '[]'; LastPoll = [string]$Feed.LastPoll; LastEventAt = [string]$Feed.LastEventAt } -Force
                Write-LogMessage -API 'AccountMonitor' -tenant $TenantFilter -message "Collecting $ContentType logs for Account Monitoring was stopped outside CIPP. CIPP starts it again on the next poll." -sev Warning -LogData (Get-CippException -Exception $_)
                continue
            }

            $Seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
            foreach ($Id in @($Feed.Recent | ConvertFrom-Json)) { $null = $Seen.Add([string]$Id) }
            $KeepFrom = $End.AddMinutes(-$OverlapMinutes)
            # Microsoft can list the same minutes again as different files, so the records processed in the overlap are kept too
            $SeenRecords = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
            $RecentRecords = @{}
            if ($Feed.RecentRecords) {
                $KeepFromUnix = ([datetimeoffset]$KeepFrom).ToUnixTimeSeconds()
                $Stored = $Feed.RecentRecords | ConvertFrom-Json -AsHashtable
                foreach ($ProcessedAt in $Stored.Keys) {
                    $SeenRecords.UnionWith([string[]]$Stored[$ProcessedAt].Split(','))
                    if ([long]$ProcessedAt -ge $KeepFromUnix) { $RecentRecords[$ProcessedAt] = $Stored[$ProcessedAt] }
                }
            }
            $NewRecords = [System.Collections.Generic.List[string]]::new()
            $Recent = [System.Collections.Generic.List[string]]::new()
            $Events = [System.Collections.Generic.List[object]]::new()
            $Wanted = [System.Collections.Generic.List[object]]::new()
            foreach ($Content in $Listing) {
                if (-not $Seen.Contains([string]$Content.contentId)) { $Wanted.Add($Content) }
            }
            # a failed download is tried again while it is still listed
            $Failed = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
            if ($Wanted.Count -gt 0) {
                $Index = 0
                foreach ($Download in Get-CIPPAuditLogContent -ContentUri @($Wanted.contentUri) -TenantFilter $TenantFilter) {
                    $Content = $Wanted[$Index++]
                    if ($Download.Error) {
                        $null = $Failed.Add([string]$Content.contentId)
                        if (([datetimeoffset]$Content.contentCreated).UtcDateTime -lt $KeepFrom) {
                            Write-LogMessage -API 'AccountMonitor' -tenant $TenantFilter -message "Could not download $ContentType logs created at $($Content.contentCreated). These events were not checked. $($Download.Error)" -sev Error
                        }
                        continue
                    }
                    foreach ($Record in $Download.Records) {
                        $RecordId = [string]$Record.Id
                        if ($RecordId) {
                            if (-not $SeenRecords.Add($RecordId)) { continue }
                            $NewRecords.Add($RecordId)
                        }
                        $Events.Add($Record)
                    }
                }
            }
            foreach ($Content in $Listing) {
                if (([datetimeoffset]$Content.contentCreated).UtcDateTime -ge $KeepFrom -and -not $Failed.Contains([string]$Content.contentId)) { $Recent.Add([string]$Content.contentId) }
            }
            if ($NewRecords.Count -gt 0) { $RecentRecords[[string]([datetimeoffset]$End).ToUnixTimeSeconds()] = $NewRecords -join ',' }
            Write-Information "AccountMonitor: $($Events.Count) new $ContentType events for $TenantFilter from $($Wanted.Count) of $($Listing.Count) listed files"
            if ($Events.Count -gt 0) {
                $Hits.AddRange(@(Invoke-CIPPAccountMonitorCheck -TenantFilter $TenantFilter -CustomerId $CustomerId -Records $Events -Settings $Item.Settings))
            }

            $null = Add-CIPPAzDataTableEntity @Table -Entity @{
                PartitionKey = $CustomerId
                RowKey       = $ContentType
                Status       = 'Active'
                Subscribed   = $true
                HighWater    = $End.ToString('o')
                Recent       = [string](ConvertTo-Json -InputObject @($Recent) -Compress)
                RecentRecords = [string](ConvertTo-Json -InputObject $RecentRecords -Compress)
                LastPoll     = $Now.ToString('o')
                LastEventAt  = if ($Events.Count -gt 0) { $Now.ToString('o') } else { [string]$Feed.LastEventAt }
            } -Force
        } catch {
            $Message = [string]$_.Exception.Message
            $Count = [int]$Feed.ErrorCount + 1
            $Status = if ($Count -ge $DisableAfterErrors) { 'Disabled' } else { 'Failed' }
            $null = Add-CIPPAzDataTableEntity @Table -Entity @{
                PartitionKey    = $CustomerId
                RowKey          = $ContentType
                Status          = $Status
                Subscribed      = $Feed.Subscribed -eq $true
                HighWater       = $HighWater
                Recent          = if ($Feed.Recent) { [string]$Feed.Recent } else { '[]' }
                RecentRecords   = [string]$Feed.RecentRecords
                LastPoll        = [string]$Feed.LastPoll
                LastEventAt     = [string]$Feed.LastEventAt
                Error           = $Message
                ErrorCount      = $Count
                LastAttempt     = $Now.ToString('o')
                BehindAlertedAt = [string]$Feed.BehindAlertedAt
            } -Force
            if ($Status -eq 'Disabled') {
                Write-LogMessage -API 'AccountMonitor' -tenant $TenantFilter -message "Account Monitoring stopped collecting $ContentType logs for this tenant because it failed $Count times in a row. Fix the cause, then resume monitoring for the tenant on the Monitoring tab of Business Email Compromise. $Message" -sev Error -LogData (Get-CippException -Exception $_)
            } elseif ($Count -eq 1) {
                Write-LogMessage -API 'AccountMonitor' -tenant $TenantFilter -message "Account Monitoring could not collect $ContentType logs for this tenant. CIPP keeps trying. $Message" -sev Warning -LogData (Get-CippException -Exception $_)
            }
        }
    }

    if ($Hits.Count -gt 0) {
        Update-CIPPAccountMonitorDetection -TenantFilter $TenantFilter -CustomerId $CustomerId -Hits $Hits -Settings $Item.Settings
    }
}
