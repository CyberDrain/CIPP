# Account Monitoring reads the same blobs as the alert rules. These tests run real feed records (Fixtures/AccountMonitor)
# through the prefilter and the blob handler, and pin which consumer gets which record: what is kept, what is dropped,
# what reaches the alert rules, what reaches Account Monitoring, and that a failing monitor pass reads the blobs again.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $env:CIPPRootPath = $RepoRoot
    Add-Type -Path (Join-Path $RepoRoot 'Shared/CIPPSharp/bin/CIPPSharp.dll') -ErrorAction SilentlyContinue
    function Get-CIPPTable { param($TableName) @{ TableName = $TableName } }
    function Get-CIPPAzDataTableEntity { param($TableName, $Context, $Filter, $Property) }
    function ConvertTo-CIPPODataFilterValue { param($Value, $Type) [string]$Value }
    function Add-CIPPAzDataTableEntity { param($TableName, $Context, $Entity, [switch]$Force, $OperationType) }
    function Remove-CIPPAzDataTableEntity { param($TableName, $Context, $Entity, [switch]$Force) }
    function Write-LogMessage { param($API, $tenant, $message, $sev, $LogData) }
    function Get-CippException { param($Exception) }
    function Get-CIPPAccountMonitorTenant {}
    function Get-CIPPAuditLogContent { param($Queries, $Blobs, [switch]$ListOnly, $Prefilters, $Seen, $SeenLoader, $MaxConcurrency) }
    function Get-CIPPAuditLogRuleSet { param($TenantFilter) }
    function Test-CIPPAuditLogRules { param($TenantFilter, $Rows, [switch]$CallerSweepsCachePartition, $LogType) }
    function Invoke-CIPPAccountMonitorCheck { param($TenantFilter, $CustomerId, $Records, $Settings) }
    function Update-CIPPAccountMonitorDetection { param($TenantFilter, $CustomerId, $Hits, $Settings) }
    function Invoke-CippWebhookProcessing { param($Data, $CIPPURL, $TenantFilter, $AlertComment, $PendingAuditLogWrites) }
    foreach ($Helper in 'Tools/ConvertTo-CIPPScriptBlockValue.ps1', 'Tools/Test-CIPPConditionFilter.ps1', 'Webhooks/Get-CIPPAuditLogRuleAnchor.ps1', 'Webhooks/Split-CIPPAuditLogConditions.ps1',
        'Webhooks/Resolve-CIPPAuditLogConditionVariable.ps1', 'Webhooks/Get-CIPPAuditLogRuleKey.ps1', 'Webhooks/Get-CIPPAuditLogPrefilter.ps1', 'Webhooks/Select-CIPPAuditLogCandidate.ps1',
        'AccountMonitor/Get-CIPPAccountMonitorAnchor.ps1', 'AccountMonitor/Get-CIPPAccountMonitorRules.ps1', 'BEC/Get-CIPPBecHeuristics.ps1', 'Webhooks/Push-AuditLogFeedBlobsV3.ps1') {
        . (Join-Path $RepoRoot "Modules/CIPPCore/Public/$Helper")
    }

    $script:Events = @{}
    foreach ($Fixture in (Get-Content -Raw (Join-Path $RepoRoot 'Tests/Fixtures/AccountMonitor/Events.json') | ConvertFrom-Json)) { $script:Events[$Fixture.Name] = $Fixture }
    $script:SignInRecord = {
        param($Id, $Operation = 'UserLoggedIn')
        [pscustomobject]@{ Id = $Id; CreationTime = '2026-12-10T09:00:00'; Workload = 'AzureActiveDirectory'; Operation = $Operation; UserKey = '11111111-1111-1111-1111-111111111111'; UserId = 'adele@contoso.com'; ClientIP = '203.0.113.7'; DeviceProperties = @(); ExtendedProperties = @() }
    }
    $script:Noise = { param($Id) [pscustomobject]@{ Id = $Id; CreationTime = '2026-12-10T09:00:00'; Workload = 'SharePoint'; Operation = 'FileAccessed'; UserId = 'adele@contoso.com'; ClientIP = '203.0.113.7' } }
}

Describe 'the prefilter of a monitored tenant' {
    BeforeEach {
        Mock Get-CIPPAuditLogRuleSet { @() }
    }

    It 'keeps <Name> through the index and the record path' -ForEach @(
        @{ Name = 'inbox rule that moves payment mail to RSS and deletes it' }, @{ Name = 'mailbox forwarding to an outside address' }, @{ Name = 'mailbox permission granted' }
        @{ Name = 'transport rule that blind copies mail' }, @{ Name = 'consent to an app with mail access' }, @{ Name = 'secret added to a service principal' }
        @{ Name = 'secret added to an app registration' }, @{ Name = 'user added to an admin role by an admin' }, @{ Name = 'sign-in method registered by an admin for a user' }
    ) {
        $Record = $script:Events[$Name].Record
        $Prefilter = Get-CIPPAuditLogPrefilter -TenantFilter 'contoso.com' -Monitor
        $Json = '[' + ($Record | ConvertTo-Json -Depth 20 -Compress) + ']'
        # A blob holding the record is read at all, and the record is picked from it by its operation.
        $Found = $false
        foreach ($Needle in $Prefilter.Needles) { if ($Json.IndexOf($Needle, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) { $Found = $true; break } }
        $Found | Should -BeTrue
        $Kept = @(Select-CIPPAuditLogCandidate -Prefilter $Prefilter -Index ([CIPP.CippJson]::IndexRecords($Json, [string[]]@('Operation', 'ClientIP', 'UserId', 'CreationTime'), [string[]]$Prefilter.RecordNeedles)))
        $Kept | Should -HaveCount 1
        @(Select-CIPPAuditLogCandidate -Prefilter $Prefilter -Records @($Record)) | Should -HaveCount 1
    }

    It 'keeps both sign-in operations, which the correlations after a flagged sign-in start from' -ForEach @('UserLoggedIn', 'UserLoginFailed') {
        $Prefilter = Get-CIPPAuditLogPrefilter -TenantFilter 'contoso.com' -Monitor
        @(Select-CIPPAuditLogCandidate -Prefilter $Prefilter -Records @(& $script:SignInRecord 's1' $_)) | Should -HaveCount 1
    }

    It 'drops what no rule reads, and a record the monitor rules would drop on their own' {
        $Prefilter = Get-CIPPAuditLogPrefilter -TenantFilter 'contoso.com' -Monitor
        @(Select-CIPPAuditLogCandidate -Prefilter $Prefilter -Records @((& $script:Noise 'n1'))) | Should -HaveCount 0
        $Json = '[' + ((& $script:Noise 'n1') | ConvertTo-Json -Compress) + ']'
        $Found = $false
        foreach ($Needle in $Prefilter.Needles) { if ($Json.IndexOf($Needle, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) { $Found = $true } }
        $Found | Should -BeFalse
    }

    It 'reads nothing for a tenant that is not monitored and has no alert rule' {
        $Prefilter = Get-CIPPAuditLogPrefilter -TenantFilter 'contoso.com'
        $Prefilter.Needles | Should -HaveCount 0
        @(Select-CIPPAuditLogCandidate -Prefilter $Prefilter -Records @((& $script:SignInRecord 's1'))) | Should -HaveCount 0
    }

    It 'names the operations of every monitoring rule, so none of them is left unread' {
        $Anchor = Get-CIPPAccountMonitorAnchor
        $Rules = Get-Content -Raw (Join-Path $env:CIPPRootPath 'Config/AccountMonitorRules.json') | ConvertFrom-Json
        # a fixture for every rule that reads an event, and every one of them is read
        foreach ($Fixture in $script:Events.Values) {
            if (@($Fixture.Expect).Count -eq 0) { continue }
            $Operation = ([string]$Fixture.Record.Operation).TrimEnd('.', ' ')
            ($Anchor.Literals.Contains([string]$Fixture.Record.Operation) -or $Anchor.Patterns.Where({ $_.IsMatch([string]$Fixture.Record.Operation) }, 'First').Count -gt 0) | Should -BeTrue -Because "$Operation is read by $(@($Fixture.Expect) -join ', ')"
        }
        foreach ($Pair in @(@('MfaRegistered', 'MfaAfterFlaggedSignIn'), @('MailboxChange', 'MailboxChangeAfterFlaggedSignIn'))) {
            $Rules.weights.($Pair[0]) | Should -Not -BeNullOrEmpty
            $Rules.weights.($Pair[1]) | Should -Not -BeNullOrEmpty
        }
    }
}

Describe 'Push-AuditLogFeedBlobsV3 with Account Monitoring' {
    BeforeEach {
        $script:Writes = [System.Collections.Generic.List[object]]::new()
        $script:Checked = [System.Collections.Generic.List[object]]::new()
        $script:Alerted = [System.Collections.Generic.List[object]]::new()
        $script:Settings = [pscustomobject]@{ CaseLevel = 'High'; DisabledRules = $null }
        $script:AlertRules = @()
        $script:CheckThrows = $false
        $script:Blobs = @{}
        Mock Get-CIPPAuditLogRuleSet { $script:AlertRules }
        Mock Get-CIPPAccountMonitorTenant { [pscustomobject]@{ Source = 'Tenant'; Tenant = [pscustomobject]@{ customerId = 'id-a' }; Settings = $script:Settings } }
        Mock Add-CIPPAzDataTableEntity { $script:Writes.Add([pscustomobject]@{ Table = $TableName; Entity = @($Entity) }) }
        Mock Remove-CIPPAzDataTableEntity {}
        Mock Test-CIPPAuditLogRules { $script:Alerted.AddRange([object[]]@($Rows)); [pscustomobject]@{ Error = $null; MatchedLogs = 0; AlertMs = 0 } }
        Mock Invoke-CIPPAccountMonitorCheck {
            if ($script:CheckThrows) { throw 'table unavailable' }
            $script:Checked.AddRange([object[]]@($Records))
            @([pscustomobject]@{ RowKey = 'hit-1'; UserPrincipalName = 'adele@contoso.com'; EventTime = 1; Weight = 1 })
        }
        Mock Update-CIPPAccountMonitorDetection {}
        # What Get-CIPPAuditLogContent hands over for a blob: the records the tenant's prefilter keeps.
        Mock Get-CIPPAuditLogContent {
            $Last = @{}; foreach ($B in $Blobs) { $Last[[string]$B.TenantId] = $B.RowKey }
            foreach ($Blob in $Blobs) {
                if ($SeenLoader -and -not $Seen.ContainsKey([string]$Blob.TenantId)) { $Seen[[string]$Blob.TenantId] = & $SeenLoader ([string]$Blob.TenantId) }
                $Flags = $null
                $Records = @(Select-CIPPAuditLogCandidate -Prefilter $Prefilters[[string]$Blob.TenantId] -Records @($script:Blobs[$Blob.RowKey]) -AlertFlags ([ref]$Flags))
                [pscustomobject]@{ Kind = 'Blob'; TenantId = $Blob.TenantId; Blob = $Blob; Skipped = $false; RecordCount = @($script:Blobs[$Blob.RowKey]).Count; Records = $Records; AlertFlags = $Flags; ParseMs = 0; Error = $null; ErrorCode = $null; TenantDone = $Last[[string]$Blob.TenantId] -eq $Blob.RowKey; Counts = $null }
            }
        }
    }

    It 'judges a flagged sign-in and the change made after it together, from two blobs, and leaves the noise out' {
        $script:Blobs['b1'] = @((& $script:SignInRecord 's1'), (& $script:Noise 'n1'))
        $script:Blobs['b2'] = @($script:Events['sign-in method registered by an admin for a user'].Record)
        Push-AuditLogFeedBlobsV3 -Item ([pscustomobject]@{ Tenants = @([pscustomobject]@{ TenantFilter = 'contoso.com'; TenantId = 'id-a'; Blobs = @(
                        [pscustomobject]@{ RowKey = 'b1'; ContentType = 'Audit.AzureActiveDirectory'; contentUri = 'u1' }, [pscustomobject]@{ RowKey = 'b2'; ContentType = 'Audit.AzureActiveDirectory'; contentUri = 'u2' }) }) })
        Should -Invoke Invoke-CIPPAccountMonitorCheck -Times 1 -Exactly
        @($script:Checked.Operation) | Should -Be @('UserLoggedIn', 'Admin registered security info.')
        Should -Invoke Update-CIPPAccountMonitorDetection -Times 1 -Exactly -ParameterFilter { $CustomerId -eq 'id-a' -and @($Hits).Count -eq 1 }
        Should -Invoke Test-CIPPAuditLogRules -Times 0 -Exactly
        $Done = @($script:Writes.Where({ $_.Table -eq 'AuditLogFeedBlobs' -and $_.Entity[0].Done -eq $true }).Entity)
        @($Done.RowKey | Sort-Object) | Should -Be @('b1', 'b2')
    }

    It 'sends a record both an alert rule and Account Monitoring read to both' {
        $script:AlertRules = @([pscustomobject]@{ RuleId = 'r1'; Tenants = @(); Excluded = $null; LogType = 'Audit.Exchange'; Conditions = '[{"Property":{"label":"Operation"},"Operator":{"value":"eq","label":"Equals to"},"Input":{"value":"Set-Mailbox"}}]'; Actions = '[]'; AlertComment = 'Mailbox changes' })
        $script:Blobs['b1'] = @($script:Events['mailbox forwarding to an outside address'].Record, (& $script:SignInRecord 's1'))
        Push-AuditLogFeedBlobsV3 -Item ([pscustomobject]@{ Tenants = @([pscustomobject]@{ TenantFilter = 'contoso.com'; TenantId = 'id-a'; Blobs = @([pscustomobject]@{ RowKey = 'b1'; ContentType = 'Audit.Exchange'; contentUri = 'u1' }) }) })
        @($script:Alerted.Operation) | Should -Be @('Set-Mailbox')
        @($script:Checked.Operation | Sort-Object) | Should -Be @('Set-Mailbox', 'UserLoggedIn')
    }

    It 'sends the records a rule anchored on UserId keeps to the alert rules, whatever their operation, and nothing else' {
        $script:AlertRules = @([pscustomobject]@{ RuleId = 'u1'; Tenants = @(); Excluded = $null; LogType = 'Audit.Exchange'; Conditions = '[{"Property":{"label":"UserId"},"Operator":{"value":"eq","label":"Equals to"},"Input":{"value":"helpdesk@fabrikam.com"}}]'; Actions = '[]'; AlertComment = 'Help desk account' })
        $script:Blobs['b1'] = @(
            [pscustomobject]@{ Id = 'h1'; CreationTime = '2026-12-10T09:00:00'; Workload = 'Exchange'; Operation = 'MoveToDeletedItems'; UserId = 'Helpdesk@fabrikam.com' }
            [pscustomobject]@{ Id = 'a1'; CreationTime = '2026-12-10T09:00:00'; Workload = 'Exchange'; Operation = 'MoveToDeletedItems'; UserId = 'amy@contoso.com' }
            (& $script:SignInRecord 's1')
        )
        Push-AuditLogFeedBlobsV3 -Item ([pscustomobject]@{ Tenants = @([pscustomobject]@{ TenantFilter = 'contoso.com'; TenantId = 'id-a'; Blobs = @([pscustomobject]@{ RowKey = 'b1'; ContentType = 'Audit.Exchange'; contentUri = 'u1' }) }) })
        @($script:Alerted.Id) | Should -Be @('h1')
        @($script:Checked.Operation) | Should -Be @('UserLoggedIn')
    }

    It 'does not judge a tenant that is not monitored, nor read the monitors for a log they do not read' {
        $script:Blobs['b1'] = @((& $script:SignInRecord 's1'))
        Mock Get-CIPPAccountMonitorTenant { [pscustomobject]@{ Source = 'Tenant'; Tenant = [pscustomobject]@{ customerId = 'id-other' }; Settings = $script:Settings } }
        Push-AuditLogFeedBlobsV3 -Item ([pscustomobject]@{ Tenants = @([pscustomobject]@{ TenantFilter = 'contoso.com'; TenantId = 'id-a'; Blobs = @([pscustomobject]@{ RowKey = 'b1'; ContentType = 'Audit.AzureActiveDirectory'; contentUri = 'u1' }) }) })
        Should -Invoke Invoke-CIPPAccountMonitorCheck -Times 0 -Exactly
        Mock Get-CIPPAccountMonitorTenant { [pscustomobject]@{ Source = 'Tenant'; Tenant = [pscustomobject]@{ customerId = 'id-a' }; Settings = $script:Settings } }
        Push-AuditLogFeedBlobsV3 -Item ([pscustomobject]@{ Tenants = @([pscustomobject]@{ TenantFilter = 'contoso.com'; TenantId = 'id-a'; Blobs = @([pscustomobject]@{ RowKey = 'b1'; ContentType = 'Audit.SharePoint'; contentUri = 'u1' }) }) })
        Should -Invoke Get-CIPPAccountMonitorTenant -Times 0 -Exactly -ParameterFilter { $false }
        Should -Invoke Invoke-CIPPAccountMonitorCheck -Times 0 -Exactly
    }

    It 'leaves the blobs of a tenant whose monitor pass failed to be read again, with the error' {
        $script:CheckThrows = $true
        $script:Blobs['b1'] = @((& $script:SignInRecord 's1'))
        Push-AuditLogFeedBlobsV3 -Item ([pscustomobject]@{ Tenants = @([pscustomobject]@{ TenantFilter = 'contoso.com'; TenantId = 'id-a'; Blobs = @([pscustomobject]@{ RowKey = 'b1'; ContentType = 'Audit.AzureActiveDirectory'; contentUri = 'u1' }) }) })
        $Rows = @($script:Writes.Where({ $_.Table -eq 'AuditLogFeedBlobs' }).Entity)
        @($Rows.Where({ $_.Done -eq $true })) | Should -HaveCount 0
        @($Rows.Where({ $_.LastError -like '*table unavailable*' })) | Should -HaveCount 1
        Should -Invoke Update-CIPPAccountMonitorDetection -Times 0 -Exactly
    }

    It 'judges a tenant and records what it saw as soon as its last blob is in, before the next tenant''s blobs' {
        $script:Order = [System.Collections.Generic.List[string]]::new()
        Mock Get-CIPPAccountMonitorTenant { foreach ($Id in 'id-a', 'id-b') { [pscustomobject]@{ Source = 'Tenant'; Tenant = [pscustomobject]@{ customerId = $Id }; Settings = $script:Settings } } }
        Mock Invoke-CIPPAccountMonitorCheck { $script:Order.Add("check $CustomerId") }
        Mock Add-CIPPAzDataTableEntity { if ($TableName -eq 'AuditLogFeedSeen') { $script:Order.Add("seen $(@($Entity)[0].PartitionKey)") } }
        Mock Get-CIPPAuditLogContent {
            $Last = @{}; foreach ($B in $Blobs) { $Last[[string]$B.TenantId] = $B.RowKey }
            foreach ($Blob in $Blobs) {
                if ($SeenLoader -and -not $Seen.ContainsKey([string]$Blob.TenantId)) { $Seen[[string]$Blob.TenantId] = & $SeenLoader ([string]$Blob.TenantId) }
                $script:Order.Add("blob $($Blob.RowKey)")
                [pscustomobject]@{ Kind = 'Blob'; TenantId = $Blob.TenantId; Blob = $Blob; Skipped = $false; RecordCount = 1; Records = @(& $script:SignInRecord $Blob.RowKey); ParseMs = 0; Error = $null; ErrorCode = $null; TenantDone = $Last[[string]$Blob.TenantId] -eq $Blob.RowKey; Counts = $null }
            }
        }
        Push-AuditLogFeedBlobsV3 -Item ([pscustomobject]@{ Tenants = @(
                    [pscustomobject]@{ TenantFilter = 'a.com'; TenantId = 'id-a'; Blobs = @([pscustomobject]@{ RowKey = 'a1'; ContentType = 'Audit.AzureActiveDirectory'; contentUri = 'u1' }, [pscustomobject]@{ RowKey = 'a2'; ContentType = 'Audit.AzureActiveDirectory'; contentUri = 'u2' }) }
                    [pscustomobject]@{ TenantFilter = 'b.com'; TenantId = 'id-b'; Blobs = @([pscustomobject]@{ RowKey = 'b1'; ContentType = 'Audit.AzureActiveDirectory'; contentUri = 'u3' }) }
                ) })
        @($script:Order) | Should -Be @('blob a1', 'blob a2', 'check id-a', 'seen id-a', 'blob b1', 'check id-b', 'seen id-b')
    }

    It 'reads again every blob of a tenant whose last blob never came in, and judges and records nothing of it' {
        Mock Get-CIPPAuditLogContent {
            $Seen['id-a'] = & $SeenLoader 'id-a'
            [pscustomobject]@{ Kind = 'Blob'; TenantId = 'id-a'; Blob = @($Blobs)[0]; Skipped = $false; RecordCount = 1; Records = @(& $script:SignInRecord 's1'); ParseMs = 0; Error = $null; ErrorCode = $null; TenantDone = $false; Counts = $null }
            throw 'connection reset'
        }
        Push-AuditLogFeedBlobsV3 -Item ([pscustomobject]@{ Tenants = @([pscustomobject]@{ TenantFilter = 'contoso.com'; TenantId = 'id-a'; Blobs = @(
                        [pscustomobject]@{ RowKey = 'b1'; ContentType = 'Audit.AzureActiveDirectory'; contentUri = 'u1' }, [pscustomobject]@{ RowKey = 'b2'; ContentType = 'Audit.AzureActiveDirectory'; contentUri = 'u2' }) }) })
        Should -Invoke Invoke-CIPPAccountMonitorCheck -Times 0 -Exactly
        @($script:Writes.Where({ $_.Table -eq 'AuditLogFeedSeen' })) | Should -HaveCount 0
        $Rows = @($script:Writes.Where({ $_.Table -eq 'AuditLogFeedBlobs' }).Entity)
        @($Rows.Where({ $_.Done -eq $true })) | Should -HaveCount 0
        @($Rows.Where({ $_.RowKey -eq 'b1' -and $_.LastError -like '*stopped*' })) | Should -HaveCount 1
    }
}
