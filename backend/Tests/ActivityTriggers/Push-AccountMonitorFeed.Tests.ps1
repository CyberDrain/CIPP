BeforeAll {
    $BackendRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    . (Join-Path $BackendRoot 'Modules/CIPPActivityTriggers/Public/Entrypoints/Activity Triggers/Account Monitoring/Push-AccountMonitorFeed.ps1')

    function Get-CIPPTable { param($TableName) @{ Name = $TableName } }
    function Get-CIPPAzDataTableEntity { param($Name, $Filter) }
    function Add-CIPPAzDataTableEntity { param($Name, $Entity, [switch]$Force) }
    function New-GraphPOSTRequest { param($uri, $tenantid, $scope, $body) }
    function New-GraphGetRequest { param($uri, $tenantid, $scope, [switch]$IncludeResponseHeaders) }
    function Get-CIPPAuditLogContent { param($ContentUri, $TenantFilter) }
    function Invoke-CIPPAccountMonitorCheck { param($TenantFilter, $CustomerId, $Records, $Settings) }
    function Update-CIPPAccountMonitorDetection { param($TenantFilter, $CustomerId, $Hits, $Settings) }
    function Start-CIPPOrchestrator { param($InputObject) }
    function Write-LogMessage { param($API, $tenant, $message, $LogData, $sev) }
    function Get-CippException { param($Exception) }

    $script:Item = @{ customerId = 'g1'; TenantFilter = 'contoso.com'; ContentTypes = @('Audit.Exchange') }
    $script:Content = {
        param($Id, $MinutesAgo)
        [pscustomobject]@{ contentId = $Id; contentUri = "https://manage.office.com/$Id"; contentCreated = [datetime]::UtcNow.AddMinutes(-$MinutesAgo).ToString('o') }
    }
}

Describe 'Push-AccountMonitorFeed' {
    BeforeEach {
        $script:Saved = $null
        $script:Feed = [pscustomobject]@{ Status = 'Active'; Subscribed = $true; HighWater = [datetime]::UtcNow.AddMinutes(-1).ToString('o'); Recent = '["seen"]' }
        $script:PausedRow = $null
        $script:LearningRow = [pscustomobject]@{ RowKey = 'Learning'; Status = 'Learned' }
        # the tenant's partition: one row per log, plus the pause and learning rows
        Mock Get-CIPPAzDataTableEntity {
            foreach ($Log in 'Audit.Exchange', 'Audit.AzureActiveDirectory') {
                if ($script:Feed) { $Row = $script:Feed.PSObject.Copy(); $Row | Add-Member -NotePropertyName RowKey -NotePropertyValue $Log -Force; $Row }
            }
            $script:PausedRow
            $script:LearningRow
        }
        Mock Add-CIPPAzDataTableEntity { if ($Entity.RowKey -eq 'Learning') { $script:LearningSaved = $Entity } else { $script:Saved = $Entity } }
        Mock Start-CIPPOrchestrator { }
        Mock New-GraphPOSTRequest { }
        Mock New-GraphGetRequest { }
        Mock Get-CIPPAuditLogContent { foreach ($Uri in $ContentUri) { @{ Records = @([pscustomobject]@{ Id = "e-$Uri" }); Error = $null } } }
        Mock Write-LogMessage { }
        Mock Invoke-CIPPAccountMonitorCheck { }
        Mock Update-CIPPAccountMonitorDetection { }
    }

    It 'starts the subscription for a tenant without a feed row and reads nothing yet' {
        $script:Feed = $null
        Push-AccountMonitorFeed -Item $script:Item

        Should -Invoke New-GraphPOSTRequest -Times 1 -Exactly -ParameterFilter { $uri -like 'https://manage.office.com/api/v1.0/g1/activity/feed/subscriptions/start?contentType=Audit.Exchange*' -and $tenantid -eq 'contoso.com' }
        Should -Invoke New-GraphGetRequest -Times 0 -Exactly
        $script:Saved.Status | Should -Be 'Active'
        $script:Saved.PartitionKey | Should -Be 'g1'
        $script:Saved.RowKey | Should -Be 'Audit.Exchange'
    }

    It 'treats an already enabled subscription as started' {
        $script:Feed = $null
        Mock New-GraphPOSTRequest { throw 'AF20024 The subscription is already enabled. No property change.' }
        Push-AccountMonitorFeed -Item $script:Item

        $script:Saved.Status | Should -Be 'Active'
    }

    It 'marks collection Failed when it cannot start, and tries again on the next poll' {
        $script:Feed = $null
        Mock New-GraphPOSTRequest { throw 'The service principal is disabled' }
        Push-AccountMonitorFeed -Item $script:Item
        $script:Saved.Status | Should -Be 'Failed'
        $script:Saved.Error | Should -Be 'The service principal is disabled'
        $script:Saved.ErrorCount | Should -Be 1
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Warning' }

        $script:Feed = [pscustomobject]$script:Saved
        Push-AccountMonitorFeed -Item $script:Item
        Should -Invoke New-GraphPOSTRequest -Times 2 -Exactly
        $script:Saved.ErrorCount | Should -Be 2
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Warning' }
    }

    It 'marks collection Failed and keeps the mark when reading the logs fails' {
        Mock New-GraphGetRequest { throw 'Too many requests' }
        Push-AccountMonitorFeed -Item $script:Item

        $script:Saved.Status | Should -Be 'Failed'
        $script:Saved.HighWater | Should -Be $script:Feed.HighWater
        $script:Saved.Recent | Should -Be '["seen"]'
        $script:Saved.Subscribed | Should -BeTrue
    }

    It 'disables collection after 10 failures in a row, whatever the errors, and stops trying' {
        Mock New-GraphGetRequest { throw 'Too many requests' }
        $script:Feed | Add-Member -NotePropertyMembers @{ Status = 'Failed'; Error = 'Access denied'; ErrorCount = 9; LastAttempt = [datetime]::UtcNow.AddSeconds(-60).ToString('o') } -Force
        Push-AccountMonitorFeed -Item $script:Item

        $script:Saved.Status | Should -Be 'Disabled'
        $script:Saved.Error | Should -Be 'Too many requests'
        $script:Saved.ErrorCount | Should -Be 10
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Error' }

        $script:Feed = [pscustomobject]$script:Saved
        Push-AccountMonitorFeed -Item $script:Item
        Should -Invoke New-GraphGetRequest -Times 1 -Exactly
    }

    It 'clears the error once collection works again' {
        $script:Feed | Add-Member -NotePropertyMembers @{ Status = 'Failed'; Error = 'Access denied'; ErrorCount = 3; LastAttempt = [datetime]::UtcNow.AddSeconds(-60).ToString('o') } -Force
        Push-AccountMonitorFeed -Item $script:Item

        $script:Saved.Status | Should -Be 'Active'
        $script:Saved.ContainsKey('ErrorCount') | Should -BeFalse
        $script:Saved.ContainsKey('Error') | Should -BeFalse
    }

    It 'starts learning the tenant''s sign-in history once, and passes the tenant''s settings to the rules' {
        $script:LearningRow = $null
        Mock New-GraphGetRequest { & $script:Content 'new' 2 }
        Push-AccountMonitorFeed -Item @{ customerId = 'g1'; TenantFilter = 'contoso.com'; ContentTypes = @('Audit.Exchange'); Settings = @{ CaseLevel = 'High' } }

        $script:LearningSaved.Status | Should -Be 'Learning'
        Should -Invoke Start-CIPPOrchestrator -Times 1 -Exactly -ParameterFilter { $InputObject.OrchestratorName -eq 'AccountMonitorLearn_g1' -and $InputObject.Priority -eq 3 -and $InputObject.Batch[0].FunctionName -eq 'AccountMonitorLearn' }
        Should -Invoke Invoke-CIPPAccountMonitorCheck -Times 1 -Exactly -ParameterFilter { $Settings.CaseLevel -eq 'High' }

        $script:LearningRow = [pscustomobject]@{ RowKey = 'Learning'; Status = 'Learning'; StartedAt = [datetime]::UtcNow.AddMinutes(-5).ToString('o') }
        Push-AccountMonitorFeed -Item $script:Item
        Should -Invoke Start-CIPPOrchestrator -Times 1 -Exactly
    }

    It 'collects nothing for a tenant that is paused' {
        $script:PausedRow = [pscustomobject]@{ RowKey = 'Paused' }
        Push-AccountMonitorFeed -Item $script:Item

        Should -Invoke New-GraphGetRequest -Times 0 -Exactly
        Should -Invoke Add-CIPPAzDataTableEntity -Times 0 -Exactly
    }

    It 'keeps the high-water mark when a stopped feed is started again' {
        $script:Feed = [pscustomobject]@{ Status = 'Stopped'; HighWater = '2026-12-01T10:00:00.0000000Z'; Recent = '[]' }
        Push-AccountMonitorFeed -Item $script:Item

        $script:Saved.Status | Should -Be 'Active'
        $script:Saved.HighWater | Should -Be '2026-12-01T10:00:00.0000000Z'
    }

    It 'downloads only content it has not processed and remembers what it processed' {
        Mock New-GraphGetRequest { (& $script:Content 'seen' 5), (& $script:Content 'new' 2) }
        Push-AccountMonitorFeed -Item $script:Item

        Should -Invoke Get-CIPPAuditLogContent -Times 1 -Exactly -ParameterFilter { $ContentUri -eq 'https://manage.office.com/new' }
        ($script:Saved.Recent | ConvertFrom-Json) | Should -Be @('seen', 'new')
        $script:Saved.LastPoll | Should -Not -BeNullOrEmpty
        $script:Saved.LastEventAt | Should -Be $script:Saved.LastPoll
        ([datetimeoffset]$script:Saved.HighWater).UtcDateTime | Should -BeGreaterThan ([datetimeoffset]$script:Feed.HighWater).UtcDateTime
    }

    It 'checks new activity before the mark moves' {
        Mock New-GraphGetRequest { (& $script:Content 'a' 3), (& $script:Content 'b' 2) }
        Push-AccountMonitorFeed -Item @{ customerId = 'g1'; TenantFilter = 'contoso.com'; ContentTypes = @('Audit.AzureActiveDirectory') }
        Should -Invoke Invoke-CIPPAccountMonitorCheck -Times 1 -Exactly -ParameterFilter { $CustomerId -eq 'g1' -and @($Records).Count -eq 2 }

        Mock Invoke-CIPPAccountMonitorCheck { throw 'table unavailable' }
        Push-AccountMonitorFeed -Item @{ customerId = 'g1'; TenantFilter = 'contoso.com'; ContentTypes = @('Audit.AzureActiveDirectory') }
        $script:Saved.Status | Should -Be 'Failed'
        $script:Saved.HighWater | Should -Be $script:Feed.HighWater
    }

    It 'reads each content type and updates detections once with the hits of both' {
        Mock New-GraphGetRequest { & $script:Content "new-$([guid]::NewGuid())" 2 }
        Mock Invoke-CIPPAccountMonitorCheck { @{ Rule = 'RiskyAddress' } }
        Push-AccountMonitorFeed -Item @{ customerId = 'g1'; TenantFilter = 'contoso.com'; ContentTypes = @('Audit.AzureActiveDirectory', 'Audit.Exchange') }

        Should -Invoke New-GraphGetRequest -Times 1 -Exactly -ParameterFilter { $uri -like '*contentType=Audit.AzureActiveDirectory*' }
        Should -Invoke New-GraphGetRequest -Times 1 -Exactly -ParameterFilter { $uri -like '*contentType=Audit.Exchange*' }
        Should -Invoke Update-CIPPAccountMonitorDetection -Times 1 -Exactly -ParameterFilter { @($Hits).Count -eq 2 }
    }

    It 'does not run the rules when nothing new arrived' {
        Mock New-GraphGetRequest { & $script:Content 'seen' 2 }
        Push-AccountMonitorFeed -Item $script:Item

        Should -Invoke Invoke-CIPPAccountMonitorCheck -Times 0 -Exactly
        Should -Invoke Update-CIPPAccountMonitorDetection -Times 0 -Exactly
        $script:Saved.LastPoll | Should -Not -BeNullOrEmpty
        $script:Saved.LastEventAt | Should -BeNullOrEmpty
    }

    It 'lists from before the high-water mark so late content is not missed' {
        $Mark = [datetime]::UtcNow.Date.AddDays(-2).AddHours(12)
        $script:Feed.HighWater = $Mark.ToString('o')
        Push-AccountMonitorFeed -Item $script:Item

        $From = $Mark.AddMinutes(-15)
        Should -Invoke New-GraphGetRequest -Times 1 -Exactly -ParameterFilter { $uri -like "*startTime=$($From.ToString('yyyy-MM-ddTHH:mm:ss'))&endTime=$($From.AddHours(24).ToString('yyyy-MM-ddTHH:mm:ss'))" }
        $script:Saved.HighWater | Should -BeLike "$($From.AddHours(24).ToString('yyyy-MM-ddTHH:mm:ss'))*"
    }

    It 'tries a failed download again while the content is still listed' {
        Mock New-GraphGetRequest { & $script:Content 'new' 2 }
        Mock Get-CIPPAuditLogContent { @{ Records = @(); Error = 'timeout' } }
        Push-AccountMonitorFeed -Item $script:Item

        $script:Saved.Recent | Should -Be '[]'
        Should -Invoke Write-LogMessage -Times 0 -Exactly
    }

    It 'logs an error when a failed download will not be listed again' {
        $script:Feed.HighWater = [datetime]::UtcNow.AddHours(-2).ToString('o')
        Mock New-GraphGetRequest { & $script:Content 'old' 90 }
        Mock Get-CIPPAuditLogContent { @{ Records = @(); Error = 'timeout' } }
        Push-AccountMonitorFeed -Item $script:Item

        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Error' }
        $script:Saved.Status | Should -Be 'Active'
    }

    It 'downloads all new content in one call and still checks the files that did arrive when one fails' {
        Mock New-GraphGetRequest { (& $script:Content 'a' 3), (& $script:Content 'b' 2) }
        Mock Get-CIPPAuditLogContent { @{ Records = @(); Error = 'timeout' }; @{ Records = @([pscustomobject]@{ Id = 'e2' }); Error = $null } }
        Push-AccountMonitorFeed -Item $script:Item

        Should -Invoke Get-CIPPAuditLogContent -Times 1 -Exactly -ParameterFilter { @($ContentUri).Count -eq 2 }
        Should -Invoke Invoke-CIPPAccountMonitorCheck -Times 1 -Exactly -ParameterFilter { @($Records).Count -eq 1 -and $Records[0].Id -eq 'e2' }
        $script:Saved.Recent | Should -Be '["b"]'
    }

    It 'skips records it already checked when Microsoft lists the same minutes as different files' {
        $script:Feed | Add-Member -NotePropertyName RecentRecords -NotePropertyValue (@{ "$([datetimeoffset]::UtcNow.AddMinutes(-1).ToUnixTimeSeconds())" = 'r1,r2' } | ConvertTo-Json -Compress)
        Mock New-GraphGetRequest { & $script:Content 'relisted' 2 }
        Mock Get-CIPPAuditLogContent { @{ Records = @([pscustomobject]@{ Id = 'r1' }, [pscustomobject]@{ Id = 'r2' }, [pscustomobject]@{ Id = 'r3' }); Error = $null } }
        Push-AccountMonitorFeed -Item $script:Item

        Should -Invoke Invoke-CIPPAccountMonitorCheck -Times 1 -Exactly -ParameterFilter { @($Records).Count -eq 1 -and $Records[0].Id -eq 'r3' }
        $Kept = $script:Saved.RecentRecords | ConvertFrom-Json -AsHashtable
        ($Kept.Values -join ',').Split(',') | Sort-Object | Should -Be @('r1', 'r2', 'r3')
    }

    It 'forgets checked records once their files can no longer be listed' {
        $script:Feed | Add-Member -NotePropertyName RecentRecords -NotePropertyValue (@{ "$([datetimeoffset]::UtcNow.AddMinutes(-40).ToUnixTimeSeconds())" = 'old1' } | ConvertTo-Json -Compress)
        Mock New-GraphGetRequest { & $script:Content 'new' 2 }
        Push-AccountMonitorFeed -Item $script:Item

        $script:Saved.RecentRecords | Should -Not -Match 'old1'
    }

    It 'asks for the same start time on the next run, so Microsoft returns the same file ids' {
        $ListFrom = [datetime]::UtcNow.AddMinutes(-21)
        $script:Feed | Add-Member -NotePropertyName ListFrom -NotePropertyValue $ListFrom.ToString('o')
        Mock New-GraphGetRequest { & $script:Content 'seen' 2 }
        Push-AccountMonitorFeed -Item $script:Item

        Should -Invoke New-GraphGetRequest -Times 1 -Exactly -ParameterFilter { $uri -like "*startTime=$($ListFrom.ToString('yyyy-MM-ddTHH:mm:ss'))&*" }
        $script:Saved.ListFrom | Should -Be $ListFrom.ToString('o')
    }

    It 'moves the start time once it is a whole overlap behind and takes over the new file ids without downloading' {
        $ListFrom = [datetime]::UtcNow.AddMinutes(-40)
        $script:Feed | Add-Member -NotePropertyName ListFrom -NotePropertyValue $ListFrom.ToString('o')
        Mock New-GraphGetRequest {
            if ($uri -like "*startTime=$($ListFrom.ToString('yyyy-MM-ddTHH:mm:ss'))&*") { & $script:Content 'seen' 2 } else { & $script:Content 'renamed' 2 }
        }
        Push-AccountMonitorFeed -Item $script:Item

        Should -Invoke New-GraphGetRequest -Times 2 -Exactly
        Should -Invoke Get-CIPPAuditLogContent -Times 0 -Exactly
        $script:Saved.Recent | Should -Be '["renamed"]'
        ([datetimeoffset]$script:Saved.ListFrom).UtcDateTime | Should -BeGreaterThan $ListFrom.AddMinutes(20)
    }

    It 'keeps the start time when a download failed, so the file is tried again under the same id' {
        $ListFrom = [datetime]::UtcNow.AddMinutes(-40)
        $script:Feed | Add-Member -NotePropertyName ListFrom -NotePropertyValue $ListFrom.ToString('o')
        Mock New-GraphGetRequest {
            if ($uri -like "*startTime=$($ListFrom.ToString('yyyy-MM-ddTHH:mm:ss'))&*") { & $script:Content 'new' 2 } else { & $script:Content 'renamed' 2 }
        }
        Mock Get-CIPPAuditLogContent { @{ Records = @(); Error = 'timeout' } }
        Push-AccountMonitorFeed -Item $script:Item

        $script:Saved.ListFrom | Should -Be $ListFrom.ToString('o')
        $script:Saved.Recent | Should -Be '[]'
    }

    It 'restarts the subscription after it was stopped outside CIPP' {
        Mock New-GraphGetRequest { throw 'AF20022 No subscription found for the specified content type.' }
        Push-AccountMonitorFeed -Item $script:Item

        $script:Saved.Status | Should -Be 'Stopped'
        $script:Saved.HighWater | Should -Be $script:Feed.HighWater
    }

    It 'skips to the oldest content the API still has after a long stall' {
        $script:Feed.HighWater = [datetime]::UtcNow.AddDays(-20).ToString('o')
        Push-AccountMonitorFeed -Item $script:Item

        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Warning' }
        ([datetimeoffset]$script:Saved.HighWater).UtcDateTime | Should -BeGreaterThan ([datetime]::UtcNow.AddDays(-7))
    }
}
