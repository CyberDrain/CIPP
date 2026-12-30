[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'New-Request only builds an in-memory request object for the tests.')]
param()

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $script:OriginalRoot = $env:CIPPRootPath
    $env:CIPPRootPath = $RepoRoot
    class HttpResponseContext { [int]$StatusCode; [object]$Body }
    $TypeAccelerators = [PowerShell].Assembly.GetType('System.Management.Automation.TypeAccelerators')
    if (-not ([System.Management.Automation.PSTypeName]'HttpStatusCode').Type) {
        $TypeAccelerators::Add('HttpStatusCode', [System.Net.HttpStatusCode])
    }
    function Get-CIPPTable { param($TableName) @{ TableName = $TableName } }
    function Get-CIPPAzDataTableEntity { param($TableName, $Filter, $Property) }
    function Add-CIPPAzDataTableEntity { param($TableName, $Entity, [switch]$Force) }
    function Remove-CIPPAzDataTableEntity { param($TableName, $Entity, [switch]$Force) }
    function Get-CIPPTenantPartitionKey { param($TenantFilter) [pscustomobject]@{ Primary = 'g1' } }
    function Get-Tenants { param([switch]$IncludeErrors) }
    function Get-CIPPTenantLookup { }
    function Test-CippTenantInScope { param($Tenant) }
    function Get-CIPPAccountMonitorTenant { }
    function Get-CIPPGeoIPLocationBatch { param($IPs) }
    function Write-LogMessage { param($message, $API, $headers, $tenant, $sev, $LogData) }
    function Get-CippException { param($Exception) [pscustomobject]@{ NormalizedError = $Exception.Exception.Message } }
    $script:Rules = Get-Content -Raw (Join-Path $RepoRoot 'Config/AccountMonitorRules.json') | ConvertFrom-Json
    foreach ($Name in 'Invoke-ExecAccountMonitorSettings', 'Invoke-ListAccountMonitorDetections', 'Invoke-ListAccountMonitorFindings', 'Invoke-ListAccountMonitorStatus', 'Invoke-ExecAccountMonitorCollection', 'Invoke-ListAccountMonitorKnownLocations', 'Invoke-ListAccountMonitorSignInMap') {
        . (Get-ChildItem -Path (Join-Path $RepoRoot 'Modules') -Recurse -Filter "$Name.ps1" | Select-Object -First 1).FullName
    }

    function New-Request {
        param($Query = @{}, $Body = $null)
        [pscustomobject]@{
            Params  = [pscustomobject]@{ CIPPEndpoint = 'AccountMonitor' }
            Headers = $null
            Query   = [pscustomobject]$Query
            Body    = $Body
        }
    }
}

AfterAll {
    $env:CIPPRootPath = $script:OriginalRoot
}

Describe 'Invoke-ExecAccountMonitorSettings' {
    BeforeEach {
        $script:Saved = $null
        $script:Stored = $null
        Mock Get-CIPPAzDataTableEntity { $script:Stored }
        Mock Add-CIPPAzDataTableEntity { $script:Saved = @($Entity) }
        Mock Remove-CIPPAzDataTableEntity { }
        Mock Write-LogMessage { }
        $script:Body = {
            param($Targets, $Extra = @{})
            $Body = @{
                Action = 'Save'; Targets = $Targets
                CaseLevel = [pscustomobject]@{ value = 'Medium'; label = 'Medium' }; RemediateLevel = ''
                ProtectedAccounts = @([pscustomobject]@{ value = ' breakglass@contoso.com '; label = 'x' }, 'svc-*@contoso.com')
                IgnoredAccounts = @([pscustomobject]@{ value = ' msp-admin@* '; label = 'x' }, '')
                AlertDestinations = @([pscustomobject]@{ value = 'PSA'; label = 'PSA' }, [pscustomobject]@{ value = 'Fax'; label = 'Fax' })
                AlertWhenBehind = $true; AlertOnAnyFlag = $true; DisabledRules = @('ImpossibleTravel', 'NotARule')
            }
            foreach ($Key in $Extra.Keys) { $Body[$Key] = $Extra[$Key] }
            [pscustomobject]$Body
        }
    }

    It 'returns the levels, rules and destinations to choose from' {
        $Response = Invoke-ExecAccountMonitorSettings -Request (New-Request -Query @{ List = 'true' }) -TriggerMetadata $null

        $Response.StatusCode | Should -Be 200
        $Response.Body.Results.Levels | Should -Be @('Low', 'Medium', 'High', 'Critical')
        $Response.Body.Results.Destinations | Should -Be @('Email', 'Webhook', 'PSA')
        $Response.Body.Results.Rules.Count | Should -Be 16
        @($Response.Body.Results.Rules.Id) | Should -Not -Contain 'MailboxChange'
        Should -Invoke Add-CIPPAzDataTableEntity -Times 0 -Exactly
    }

    It 'saves a full set of settings for each target, typed as All Tenants, group or tenant' {
        $Targets = @(
            [pscustomobject]@{ value = 'AllTenants'; label = '*All Tenants (AllTenants)' }
            [pscustomobject]@{ value = 'grp1'; label = 'Gold'; type = 'Group' }
            [pscustomobject]@{ value = 'g1'; label = 'Contoso (contoso.com)'; type = 'Tenant' }
        )
        $Response = Invoke-ExecAccountMonitorSettings -Request (New-Request -Body (& $script:Body $Targets)) -TriggerMetadata $null

        $Response.StatusCode | Should -Be 200
        @($script:Saved.RowKey) | Should -Be @('AllTenants', 'grp1', 'g1')
        @($script:Saved.Type) | Should -Be @('AllTenants', 'Group', 'Tenant')
        $script:Saved[0].Label | Should -Be 'All Tenants'
        @($script:Saved.PartitionKey | Select-Object -Unique) | Should -Be @('AccountMonitor')
        $script:Saved[2].CaseLevel | Should -Be 'Medium'
        $script:Saved[2].RemediateLevel | Should -Be ''
        $script:Saved[2].ProtectedAccounts | Should -Be '["breakglass@contoso.com","svc-*@contoso.com"]'
        $script:Saved[2].IgnoredAccounts | Should -Be '["msp-admin@*"]'
        $script:Saved[2].AlertDestinations | Should -Be '["PSA"]'
        $script:Saved[2].AlertWhenBehind | Should -BeTrue
        $script:Saved[2].AlertOnAnyFlag | Should -BeTrue
        $script:Saved[2].DisabledRules | Should -Be '["ImpossibleTravel"]'
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Info' -and $tenant -eq 'Global' }
    }

    It 'keeps an entry paused when its settings are saved again' {
        $script:Stored = [pscustomobject]@{ RowKey = 'grp1'; Type = 'Group'; Label = 'Gold'; Paused = $true }
        $null = Invoke-ExecAccountMonitorSettings -Request (New-Request -Body (& $script:Body @([pscustomobject]@{ value = 'grp1'; label = 'Gold'; type = 'Group' }))) -TriggerMetadata $null

        $script:Saved[0].Paused | Should -BeTrue
    }

    It 'refuses <Name>' -ForEach @(
        @{ Name = 'a level that does not exist'; Extra = @{ RemediateLevel = 'Extreme' } }
        @{ Name = 'settings without a target'; Extra = @{ Targets = @() } }
        @{ Name = 'an unknown action'; Extra = @{ Action = 'Nuke' } }
    ) {
        $Response = Invoke-ExecAccountMonitorSettings -Request (New-Request -Body (& $script:Body @([pscustomobject]@{ value = 'g1'; label = 'Contoso' }) $Extra)) -TriggerMetadata $null

        $Response.StatusCode | Should -Be 400
        Should -Invoke Add-CIPPAzDataTableEntity -Times 0 -Exactly
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Warning' }
    }

    It 'removes an entry and logs it, and answers 404 when it is already gone' {
        $script:Stored = [pscustomobject]@{ RowKey = 'AllTenants'; Type = 'AllTenants'; Label = 'All Tenants' }
        $Response = Invoke-ExecAccountMonitorSettings -Request (New-Request -Body ([pscustomobject]@{ Action = 'Remove'; EntryId = 'AllTenants' })) -TriggerMetadata $null
        $Response.StatusCode | Should -Be 200
        Should -Invoke Remove-CIPPAzDataTableEntity -Times 1 -Exactly
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Info' }

        $script:Stored = $null
        $Response = Invoke-ExecAccountMonitorSettings -Request (New-Request -Body ([pscustomobject]@{ Action = 'Remove'; EntryId = 'AllTenants' })) -TriggerMetadata $null
        $Response.StatusCode | Should -Be 404
    }

    It 'returns 500 and logs an error when the settings cannot be stored' {
        Mock Add-CIPPAzDataTableEntity { throw 'table unavailable' }
        $Response = Invoke-ExecAccountMonitorSettings -Request (New-Request -Body (& $script:Body @([pscustomobject]@{ value = 'g1'; label = 'Contoso' }))) -TriggerMetadata $null

        $Response.StatusCode | Should -Be 500
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Error' }
    }
}

Describe 'Invoke-ListAccountMonitorDetections' {
    BeforeEach {
        Mock Get-Tenants {
            [pscustomobject]@{ customerId = 'g1'; defaultDomainName = 'contoso.com' }
            [pscustomobject]@{ customerId = 'g2'; defaultDomainName = 'fabrikam.com' }
        }
        Mock Get-CIPPAzDataTableEntity {
            [pscustomobject]@{
                PartitionKey = 'g1'; UserPrincipalName = 'adele@contoso.com'; UserId = 'u1'; Level = 'High'; Score = 9; Start = 1796893200; LastHit = 1796896800; CaseId = 'case-1'; RemediatedAt = '2026-12-10T10:00:00.0000000Z'
                Rules             = '[{"Rule":"SessionReuse","Weight":5,"Count":2},{"Rule":"MailboxChange","Weight":0,"Count":1}]'
                Remediation       = '[{"Action":"RevokeSessions","state":"success","resultText":"Revoked sessions"}]'
            }
            [pscustomobject]@{ PartitionKey = 'g1'; UserPrincipalName = 'megan@contoso.com'; UserId = 'u2'; Level = 'Low'; Score = 3; Start = 1796893200; LastHit = 1796893200; CaseId = ''; Rules = '[{"Rule":"AdminRoleAdded","Weight":3,"Count":1}]'; Remediation = ''; RemediatedAt = '' }
        }
    }

    It 'lists the tenant''s flagged accounts with findings in plain words' {
        $Response = Invoke-ListAccountMonitorDetections -Request (New-Request -Query @{ tenantFilter = 'contoso.com' }) -TriggerMetadata $null

        $Response.StatusCode | Should -Be 200
        $Response.Body.Count | Should -Be 2
        $Response.Body[0].Tenant | Should -Be 'contoso.com'
        $Response.Body[0].Findings.Count | Should -Be 1
        $Response.Body[0].Findings[0].Label | Should -Be $script:Rules.labels.SessionReuse
        $Response.Body[0].Findings[0].Weight | Should -Be 5
        $Response.Body[0].Start | Should -Be 1796893200
        $Response.Body[0].Levels.High | Should -Be $script:Rules.levels.High
        $Response.Body[0].FirstFlagged    | Should -BeLike '2026-12-10T09:00:00*'
        $Response.Body[0].Remediated | Should -BeTrue
        $Response.Body[0].Remediation[0].By | Should -Be 'Account Monitoring'
        $Response.Body[0].Remediation[0].Actions | Should -Be @('RevokeSessions')
        $Response.Body[0].Remediation[0].Results[0].resultText | Should -Be 'Revoked sessions'
        $Response.Body[1].Remediated | Should -BeFalse
        $Response.Body[1].Remediation.Count | Should -Be 0
        Should -Invoke Get-CIPPAzDataTableEntity -Times 1 -Exactly -ParameterFilter { $Filter -eq "PartitionKey eq 'g1'" }
    }

    It 'lists every tenant the caller can see for All Tenants, named by tenant' {
        Mock Get-CIPPAzDataTableEntity {
            [pscustomobject]@{ PartitionKey = 'g2'; UserPrincipalName = 'megan@fabrikam.com'; UserId = 'u2'; Level = 'Low'; Score = 3; Start = 1796893200; LastHit = 1796893200; CaseId = ''; Rules = '[]'; Remediation = ''; RemediatedAt = '' }
            [pscustomobject]@{ PartitionKey = 'not-visible'; UserPrincipalName = 'x@other.com'; UserId = 'u3'; Level = 'Low'; Score = 3; Start = 1796893200; LastHit = 1796893200; CaseId = ''; Rules = '[]'; Remediation = ''; RemediatedAt = '' }
        }
        $Response = Invoke-ListAccountMonitorDetections -Request (New-Request -Query @{ tenantFilter = 'AllTenants' }) -TriggerMetadata $null

        $Response.Body.Count | Should -Be 1
        $Response.Body[0].Tenant | Should -Be 'fabrikam.com'
        Should -Invoke Get-CIPPAzDataTableEntity -Times 1 -Exactly -ParameterFilter { -not $Filter }
    }

    It 'returns 500 when the table cannot be read' {
        Mock Get-CIPPAzDataTableEntity { throw 'table unavailable' }
        $Response = Invoke-ListAccountMonitorDetections -Request (New-Request -Query @{ tenantFilter = 'contoso.com' }) -TriggerMetadata $null

        $Response.StatusCode | Should -Be 500
    }
}

Describe 'Invoke-ListAccountMonitorFindings' {
    BeforeEach {
        Mock Get-CIPPAzDataTableEntity {
            [pscustomobject]@{ UserPrincipalName = 'adele@contoso.com'; Rule = 'ImpossibleTravel'; Weight = 3; EventTime = 1796893200; Details = '{"IP":"192.0.2.9","Country":"SG","ASN":"64520","FromIP":"203.0.113.5","FromCountry":"NL","Kilometers":10500,"Minutes":60}' }
            [pscustomobject]@{ UserPrincipalName = 'adele@contoso.com'; Rule = 'SuspiciousInboxRule'; Weight = 4; EventTime = 1796893500; Details = '{"Operation":"New-InboxRule","Reasons":["Deletes mail","Forwards or redirects mail"]}' }
            [pscustomobject]@{ UserPrincipalName = 'adele@contoso.com'; Rule = 'MailboxChange'; Weight = 0; EventTime = 1796893500; Details = '{"Operation":"New-InboxRule"}' }
            [pscustomobject]@{ UserPrincipalName = 'megan@contoso.com'; Rule = 'RiskyAddress'; Weight = 3; EventTime = 1796893600; Details = '{"IP":"198.51.100.7","Reason":"Hosting provider"}' }
        }
    }

    It 'lists the account''s findings within the detection, with where each came from' {
        $Response = Invoke-ListAccountMonitorFindings -Request (New-Request -Query @{ tenantFilter = 'contoso.com'; userPrincipalName = 'adele@contoso.com'; start = '1796893200' }) -TriggerMetadata $null

        $Response.StatusCode | Should -Be 200
        $Response.Body.Count | Should -Be 2
        $Response.Body[0].Finding | Should -Be $script:Rules.labels.ImpossibleTravel
        $Response.Body[0].Address | Should -Be '192.0.2.9'
        $Response.Body[0].Country | Should -Be 'SG'
        $Response.Body[0].Network | Should -Be 'AS64520'
        $Response.Body[0].Details | Should -Be '10500 km from 203.0.113.5 (NL) in 60 minutes'
        $Response.Body[0].EventDateTime | Should -BeLike '2026-12-10T09:00:00*'
        $Response.Body[1].Details | Should -Be 'Deletes mail. Forwards or redirects mail'
        Should -Invoke Get-CIPPAzDataTableEntity -Times 1 -Exactly -ParameterFilter { $Filter -eq "PartitionKey eq 'g1' and RowKey gt '1796806800' and RowKey lt '1796979600'" }
    }

    It 'refuses a request without the account or the detection' {
        $Response = Invoke-ListAccountMonitorFindings -Request (New-Request -Query @{ tenantFilter = 'contoso.com'; userPrincipalName = 'adele@contoso.com' }) -TriggerMetadata $null

        $Response.StatusCode | Should -Be 400
    }
}

Describe 'Invoke-ListAccountMonitorStatus' {
    BeforeEach {
        $script:All = [pscustomobject]@{ RowKey = 'AllTenants'; Type = 'AllTenants'; Label = 'All Tenants'; CaseLevel = 'High'; AlertDestinations = '["Email"]'; DisabledRules = '["ImpossibleTravel"]'; AlertWhenBehind = $true }
        $script:Gold = [pscustomobject]@{ RowKey = 'grp1'; Type = 'Group'; Label = 'Gold'; CaseLevel = 'Medium'; Paused = $true }
        $script:Own = [pscustomobject]@{ RowKey = 'g2'; Type = 'Tenant'; Label = 'Fabrikam'; CaseLevel = 'Low'; ProtectedAccounts = '["svc-*@fabrikam.com"]'; IgnoredAccounts = '["msp-admin@*"]' }
        $Tenant = { param($Id, $Domain, $Name) [pscustomobject]@{ customerId = $Id; defaultDomainName = $Domain; displayName = $Name } }
        $script:Covered = @(
            [pscustomobject]@{ Tenant = (& $Tenant 'g1' 'contoso.com' 'Contoso'); Source = 'AllTenants'; Settings = $script:All; Groups = @() }
            [pscustomobject]@{ Tenant = (& $Tenant 'g2' 'fabrikam.com' 'Fabrikam'); Source = 'Tenant'; Settings = $script:Own; Groups = @() }
            [pscustomobject]@{ Tenant = (& $Tenant 'g3' 'tailspin.com' 'Tailspin'); Source = 'Group'; Settings = $script:Gold; Groups = @('Gold') }
            [pscustomobject]@{ Tenant = (& $Tenant 'g4' 'wingtip.com' 'Wingtip'); Source = 'Conflict'; Settings = $null; Groups = @('Gold', 'Silver') }
        )
        Mock Get-CIPPAccountMonitorTenant { $script:Covered }
        Mock Get-CIPPAzDataTableEntity {
            if ($TableName -eq 'Settings') { return $script:All, $script:Gold, $script:Own }
            if ($TableName -eq 'AuditLogFeedCursor') {
                # Where each log is read up to is in the audit log feed's cursors, by tenant default domain.
                [pscustomobject]@{ PartitionKey = 'g1'; RowKey = 'Audit.AzureActiveDirectory'; LastSuccessUtc = [datetime]::UtcNow.AddMinutes(-2).ToString('o'); LastEventUtc = [datetime]::UtcNow.AddMinutes(-5).ToString('o') }
                [pscustomobject]@{ PartitionKey = 'g1'; RowKey = 'Audit.Exchange'; LastSuccessUtc = [datetime]::UtcNow.AddMinutes(-2).ToString('o') }
                [pscustomobject]@{ PartitionKey = 'g2'; RowKey = 'Audit.AzureActiveDirectory'; LastSuccessUtc = [datetime]::UtcNow.AddMinutes(-2).ToString('o') }
                [pscustomobject]@{ PartitionKey = 'g2'; RowKey = 'Audit.Exchange'; LastErrorCode = 'NoAuditLog'; LastError = 'The service principal is disabled' }
                return
            }
            [pscustomobject]@{ PartitionKey = 'g1'; RowKey = 'Learning'; Status = 'Learned'; StartedAt = '2026-12-18T09:00:00.0000000Z'; CompletedAt = '2026-12-18T09:04:00.0000000Z'; Accounts = 42 }
            [pscustomobject]@{ PartitionKey = 'g2'; RowKey = 'Learning'; Status = 'Learning' }
        }
    }

    It 'lists the entries, then one row per tenant with its health, logs, learning state and where its settings come from' {
        $Response = Invoke-ListAccountMonitorStatus -Request (New-Request -Query @{ tenantFilter = 'AllTenants' }) -TriggerMetadata $null

        $Response.StatusCode | Should -Be 200
        @($Response.Body.Name) | Should -Be @('All Tenants', 'Gold (tenant group)', 'Contoso (via All Tenants)', 'Fabrikam', 'Tailspin (via Gold)', 'Wingtip (conflict)')
        @($Response.Body.Health) | Should -Be @('1 of 1 tenants healthy', 'Paused', '2 healthy', '1/2 healthy', 'Paused', 'Conflict')
        @($Response.Body.Type) | Should -Be @('AllTenants', 'Group', 'Tenant', 'Tenant', 'Tenant', 'Tenant')
        @($Response.Body.EntryId) | Should -Be @('AllTenants', 'grp1', 'g1', 'g2', 'g3', 'g4')

        $Contoso = $Response.Body[2]
        $Contoso.Tenant | Should -Be 'contoso.com'
        $Contoso.Source | Should -Be 'AllTenants'
        $Contoso.ActiveDirectory | Should -Be 'Healthy'
        $Contoso.Learning | Should -Be 'Learned'
        $Contoso.LearnedAccounts | Should -Be 42
        $Contoso.LearningCompleted | Should -Be '2026-12-18T09:04:00.0000000Z'
        $Contoso.CaseLevel | Should -Be 'High'
        $Contoso.AlertDestinations | Should -Be @('Email')
        $Contoso.AlertWhenBehind | Should -BeTrue
        $Contoso.RulesSwitchedOff | Should -Be @($script:Rules.labels.ImpossibleTravel)

        $Fabrikam = $Response.Body[3]
        $Fabrikam.Exchange | Should -Be 'Failed'
        $Fabrikam.ExchangeError | Should -Be 'The service principal is disabled'
        $Fabrikam.Learning | Should -Be 'Learning'
        $Fabrikam.ProtectedAccounts | Should -Be @('svc-*@fabrikam.com')
        $Fabrikam.IgnoredAccounts | Should -Be @('msp-admin@*')

        $Response.Body[4].Exchange | Should -Be 'Starting'
        $Response.Body[4].ActiveDirectory | Should -Be 'Starting'
        $Response.Body[5].Conflict | Should -BeLike '*Gold, Silver*'
        $Response.Body[5].CaseLevel | Should -Be ''
    }

    It 'shows only the selected tenant, without the entries' {
        $Response = Invoke-ListAccountMonitorStatus -Request (New-Request -Query @{ tenantFilter = 'fabrikam.com' }) -TriggerMetadata $null

        @($Response.Body.Name) | Should -Be @('Fabrikam')
    }
}

Describe 'Invoke-ExecAccountMonitorCollection' {
    BeforeEach {
        $script:Written = [System.Collections.Generic.List[object]]::new()
        $script:Rows = @(
            [pscustomobject]@{ PartitionKey = 'g1'; RowKey = 'Paused' }
            [pscustomobject]@{ PartitionKey = 'g1'; RowKey = 'Learning'; Status = 'Learned' }
        )
        $script:Entry = [pscustomobject]@{ PartitionKey = 'AccountMonitor'; RowKey = 'AllTenants'; Type = 'AllTenants'; Label = 'All Tenants'; CaseLevel = 'High' }
        $script:Cursors = @(
            [pscustomobject]@{ PartitionKey = 'g1'; RowKey = 'Audit.Exchange'; Attempts = 4; NextAttemptUtc = [datetime]::UtcNow.AddHours(1); LastErrorCode = 'Listing' }
            [pscustomobject]@{ PartitionKey = 'g1'; RowKey = 'Audit.AzureActiveDirectory'; LastSuccessUtc = [datetime]::UtcNow }
        )
        Mock Get-CIPPAzDataTableEntity { if ($TableName -eq 'Settings') { $script:Entry } elseif ($TableName -eq 'AuditLogFeedCursor') { $script:Cursors } else { $script:Rows } }
        Mock Add-CIPPAzDataTableEntity { $script:Written.Add($Entity) }
        Mock Remove-CIPPAzDataTableEntity { }
        Mock Write-LogMessage { }
        Mock Get-CIPPTenantLookup { @{ g1 = [pscustomobject]@{ customerId = 'g1'; defaultDomainName = 'contoso.com' } } }
        Mock Test-CippTenantInScope { $true }
        function Get-CippErrorStatusCode { param($ErrorRecord) if ($ErrorRecord.Exception -is [System.Management.Automation.ItemNotFoundException]) { [HttpStatusCode]::NotFound } else { [HttpStatusCode]::InternalServerError } }
    }

    It 'pauses a tenant with its own row and logs it' {
        $Response = Invoke-ExecAccountMonitorCollection -Request (New-Request -Body ([pscustomobject]@{ tenantFilter = 'contoso.com'; Action = 'Pause'; Type = 'Tenant'; EntryId = 'g1' })) -TriggerMetadata $null

        $Response.StatusCode | Should -Be 200
        $script:Written[0].PartitionKey | Should -Be 'g1'
        $script:Written[0].RowKey | Should -Be 'Paused'
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Info' -and $tenant -eq 'contoso.com' }
    }

    It 'resumes a tenant: removes the pause and has a failed feed tried again straight away' {
        $Response = Invoke-ExecAccountMonitorCollection -Request (New-Request -Body ([pscustomobject]@{ tenantFilter = 'contoso.com'; Action = 'Resume'; Type = 'Tenant'; EntryId = 'g1' })) -TriggerMetadata $null

        $Response.StatusCode | Should -Be 200
        Should -Invoke Remove-CIPPAzDataTableEntity -Times 1 -Exactly -ParameterFilter { $Entity.RowKey -eq 'Paused' }
        $script:Written.Count | Should -Be 1
        $script:Written[0].RowKey | Should -Be 'Audit.Exchange'
        $script:Written[0].PartitionKey | Should -Be 'g1'
        Should -Invoke Get-CIPPAzDataTableEntity -Times 1 -Exactly -ParameterFilter { $TableName -eq 'AuditLogFeedCursor' -and $Filter -eq "PartitionKey eq 'g1'" }
        $script:Written[0].Attempts | Should -Be 0
        $script:Written[0].NextAttemptUtc | Should -BeLessOrEqual ([datetime]::UtcNow)
    }

    It 'pauses and resumes All Tenants or a group on its settings, keeping the settings' {
        $null = Invoke-ExecAccountMonitorCollection -Request (New-Request -Body ([pscustomobject]@{ tenantFilter = 'AllTenants'; Action = 'Pause'; Type = 'AllTenants'; EntryId = 'AllTenants' })) -TriggerMetadata $null
        $script:Written[0].Paused | Should -BeTrue
        $script:Written[0].CaseLevel | Should -Be 'High'

        $null = Invoke-ExecAccountMonitorCollection -Request (New-Request -Body ([pscustomobject]@{ tenantFilter = 'AllTenants'; Action = 'Resume'; Type = 'AllTenants'; EntryId = 'AllTenants' })) -TriggerMetadata $null
        $script:Written[1].Paused | Should -BeFalse
    }

    It 'resets learning for a tenant: removes what was learned and the learning marker' {
        Mock Get-CIPPAzDataTableEntity {
            if ($TableName -eq 'AccountMonitorBaseline') { [pscustomobject]@{ PartitionKey = 'g1'; RowKey = 'u1' }; [pscustomobject]@{ PartitionKey = 'g1'; RowKey = 'u2' } }
            elseif ($Filter -like "*RowKey eq 'Learning'") { [pscustomobject]@{ PartitionKey = 'g1'; RowKey = 'Learning'; Status = 'Learned' } }
        }
        $Response = Invoke-ExecAccountMonitorCollection -Request (New-Request -Body ([pscustomobject]@{ tenantFilter = 'contoso.com'; Action = 'ResetLearning'; Type = 'Tenant'; EntryId = 'g1' })) -TriggerMetadata $null

        $Response.StatusCode | Should -Be 200
        $Response.Body.Results | Should -BeLike '*2 accounts*'
        Should -Invoke Remove-CIPPAzDataTableEntity -Times 1 -Exactly -ParameterFilter { $TableName -eq 'AccountMonitorBaseline' -and @($Entity).Count -eq 2 }
        Should -Invoke Remove-CIPPAzDataTableEntity -Times 1 -Exactly -ParameterFilter { $TableName -eq 'AccountMonitorFeed' -and $Entity.RowKey -eq 'Learning' }
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Info' }
    }

    It 'logs the tenant that was changed, not the tenantFilter sent along' {
        $null = Invoke-ExecAccountMonitorCollection -Request (New-Request -Body ([pscustomobject]@{ tenantFilter = 'fabrikam.com'; Action = 'Pause'; Type = 'Tenant'; EntryId = 'g1' })) -TriggerMetadata $null

        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Info' -and $tenant -eq 'contoso.com' }
    }

    It 'refuses <Action> for a tenant outside the caller''s scope' -ForEach @(@{ Action = 'Pause' }, @{ Action = 'Resume' }, @{ Action = 'ResetLearning' }) {
        Mock Test-CippTenantInScope { $false }
        Mock Get-CIPPTenantLookup { @{} }
        $Response = Invoke-ExecAccountMonitorCollection -Request (New-Request -Body ([pscustomobject]@{ tenantFilter = 'contoso.com'; Action = $Action; Type = 'Tenant'; EntryId = 'g2' })) -TriggerMetadata $null

        $Response.StatusCode | Should -Be 403
        Should -Invoke Add-CIPPAzDataTableEntity -Times 0 -Exactly
        Should -Invoke Remove-CIPPAzDataTableEntity -Times 0 -Exactly
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Warning' }
    }

    It 'refuses the <Type> entry for a caller limited to some tenants' -ForEach @(@{ Type = 'AllTenants'; EntryId = 'AllTenants' }, @{ Type = 'Group'; EntryId = 'grp9' }) {
        Mock Test-CippTenantInScope { $false } -ParameterFilter { $Tenant -eq 'AllTenants' }
        $Response = Invoke-ExecAccountMonitorCollection -Request (New-Request -Body ([pscustomobject]@{ tenantFilter = 'contoso.com'; Action = 'Pause'; Type = $Type; EntryId = $EntryId })) -TriggerMetadata $null

        $Response.StatusCode | Should -Be 403
        Should -Invoke Add-CIPPAzDataTableEntity -Times 0 -Exactly
    }

    It 'answers 404 for a tenant that does not exist' {
        $Response = Invoke-ExecAccountMonitorCollection -Request (New-Request -Body ([pscustomobject]@{ Action = 'Pause'; Type = 'Tenant'; EntryId = 'nope' })) -TriggerMetadata $null

        $Response.StatusCode | Should -Be 404
        Should -Invoke Add-CIPPAzDataTableEntity -Times 0 -Exactly
    }

    It 'refuses to reset learning for All Tenants or a group' {
        $Response = Invoke-ExecAccountMonitorCollection -Request (New-Request -Body ([pscustomobject]@{ Action = 'ResetLearning'; Type = 'AllTenants'; EntryId = 'AllTenants' })) -TriggerMetadata $null

        $Response.StatusCode | Should -Be 400
        Should -Invoke Remove-CIPPAzDataTableEntity -Times 0 -Exactly
    }

    It 'answers 404 when the group or All Tenants entry is gone' {
        $script:Entry = $null
        $Response = Invoke-ExecAccountMonitorCollection -Request (New-Request -Body ([pscustomobject]@{ Action = 'Pause'; Type = 'Group'; EntryId = 'grp9' })) -TriggerMetadata $null

        $Response.StatusCode | Should -Be 404
    }

    It 'refuses an unknown action' {
        $Response = Invoke-ExecAccountMonitorCollection -Request (New-Request -Body ([pscustomobject]@{ tenantFilter = 'contoso.com'; Action = 'Delete'; EntryId = 'g1' })) -TriggerMetadata $null

        $Response.StatusCode | Should -Be 400
        Should -Invoke Add-CIPPAzDataTableEntity -Times 0 -Exactly
    }
}

Describe 'Invoke-ListAccountMonitorKnownLocations' {
    BeforeEach {
        Mock Get-CIPPAzDataTableEntity {
            [pscustomobject]@{ RowKey = 'u1'; UserPrincipalName = 'adele@contoso.com'; Data = '{"IPs":{"203.0.113.5":{"FirstSeen":1796893200,"LastSeen":1796896800,"SignIns":12,"Country":"NL","ASN":"64500"},"198.51.100.8":{"FirstSeen":1796893200,"LastSeen":1796893200,"SignIns":1}},"ASNs":{},"Countries":{}}' }
            [pscustomobject]@{ RowKey = 'u2'; Data = '{"IPs":{"192.0.2.9":{"FirstSeen":1796893200,"LastSeen":1796893200,"SignIns":3,"Country":"SG","ASN":""}},"ASNs":{},"Countries":{}}' }
        }
    }

    It 'lists one row per account and address, named by the account' {
        $Response = Invoke-ListAccountMonitorKnownLocations -Request (New-Request -Query @{ tenantFilter = 'contoso.com' }) -TriggerMetadata $null

        $Response.StatusCode | Should -Be 200
        $Response.Body.Count | Should -Be 3
        $Row = @($Response.Body).Where({ $_.Address -eq '203.0.113.5' })[0]
        $Row.UserPrincipalName | Should -Be 'adele@contoso.com'
        $Row.Country | Should -Be 'NL'
        $Row.Network | Should -Be 'AS64500'
        $Row.SignIns | Should -Be 12
        $Row.FirstSeen | Should -BeLike '2026-12-10T09:00:00*'
        @($Response.Body).Where({ $_.Address -eq '192.0.2.9' })[0].UserPrincipalName | Should -Be 'u2'
        Should -Invoke Get-CIPPAzDataTableEntity -Times 1 -Exactly -ParameterFilter { $Filter -eq "PartitionKey eq 'g1'" }
    }

    It 'returns 500 when the table cannot be read' {
        Mock Get-CIPPAzDataTableEntity { throw 'table unavailable' }
        (Invoke-ListAccountMonitorKnownLocations -Request (New-Request -Query @{ tenantFilter = 'contoso.com' }) -TriggerMetadata $null).StatusCode | Should -Be 500
    }
}

Describe 'Invoke-ListAccountMonitorSignInMap' {
    BeforeEach {
        Mock Get-Tenants { [pscustomobject]@{ customerId = 'g1'; defaultDomainName = 'contoso.com' } }
        Mock Get-CIPPGeoIPLocationBatch { @{ '198.51.100.1' = [pscustomobject]@{ Lat = 51.92; Lon = 4.48 } } }
        Mock Get-CIPPAzDataTableEntity {
            [pscustomobject]@{ PartitionKey = 'g1'; RowKey = 'u1'; UserPrincipalName = 'adele@contoso.com'; Data = '{"IPs":{"203.0.113.5":{"SignIns":10,"Country":"NL","Lat":52.37,"Lon":4.9},"203.0.113.6":{"SignIns":2,"Country":"NL","Lat":52.41,"Lon":4.88},"192.0.2.9":{"SignIns":1,"Country":"SG","Lat":1.35,"Lon":103.82}}}' }
            [pscustomobject]@{ PartitionKey = 'g1'; RowKey = 'u2'; Data = '{"IPs":{"203.0.113.5":{"SignIns":4,"Country":"NL","Lat":52.37,"Lon":4.9},"198.51.100.1":{"SignIns":7,"Country":"NL"}}}' }
            [pscustomobject]@{ PartitionKey = 'g1'; RowKey = 'u3' }
            [pscustomobject]@{ PartitionKey = 'other'; RowKey = 'u9'; Data = '{"IPs":{"192.0.2.10":{"SignIns":3,"Country":"US","Lat":40.7,"Lon":-74.0}}}' }
        }
    }

    It 'groups the learned locations of a tenant by place, adding up sign-ins and counting accounts' {
        $Response = Invoke-ListAccountMonitorSignInMap -Request (New-Request -Query @{ tenantFilter = 'contoso.com' }) -TriggerMetadata $null

        $Response.StatusCode | Should -Be 200
        $Amsterdam = @($Response.Body).Where({ $_.Latitude -eq 52.4 })
        $Amsterdam.Count | Should -Be 1
        $Amsterdam[0].Latitude | Should -Be 52.4
        $Amsterdam[0].Longitude | Should -Be 4.9
        $Amsterdam[0].SignIns | Should -Be 16
        $Amsterdam[0].Accounts | Should -Be 2
        $Adele = @($Amsterdam[0].Users).Where({ $_.UserPrincipalName -eq 'adele@contoso.com' })[0]
        $Adele.SignIns | Should -Be 12
        @($Adele.Addresses | Sort-Object) | Should -Be @('203.0.113.5', '203.0.113.6')
        @($Amsterdam[0].Users).Where({ $_.UserPrincipalName -eq 'u2' })[0].SignIns | Should -Be 4
        Should -Invoke Get-CIPPAzDataTableEntity -Times 1 -Exactly -ParameterFilter { $Filter -eq "PartitionKey eq 'g1'" -and 'RowKey' -in $Property }
    }

    It 'looks up the place of an address learned before coordinates were stored, and only those' {
        $Response = Invoke-ListAccountMonitorSignInMap -Request (New-Request -Query @{ tenantFilter = 'contoso.com' }) -TriggerMetadata $null

        $Rotterdam = @($Response.Body).Where({ $_.Latitude -eq 51.9 })[0]
        $Rotterdam.SignIns | Should -Be 7
        $Rotterdam.Accounts | Should -Be 1
        Should -Invoke Get-CIPPGeoIPLocationBatch -Times 1 -Exactly -ParameterFilter { @($IPs) -join ',' -eq '198.51.100.1' }
    }

    It 'leaves out tenants the caller cannot see for All Tenants' {
        $Response = Invoke-ListAccountMonitorSignInMap -Request (New-Request -Query @{ tenantFilter = 'AllTenants' }) -TriggerMetadata $null

        @($Response.Body.Country | Sort-Object -Unique) | Should -Be @('NL', 'SG')
    }

    It 'returns 500 when the table cannot be read' {
        Mock Get-CIPPAzDataTableEntity { throw 'table unavailable' }
        (Invoke-ListAccountMonitorSignInMap -Request (New-Request -Query @{ tenantFilter = 'contoso.com' }) -TriggerMetadata $null).StatusCode | Should -Be 500
    }
}
