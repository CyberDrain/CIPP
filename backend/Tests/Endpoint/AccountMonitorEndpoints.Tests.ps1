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
    function Get-CIPPAzDataTableEntity { param($TableName, $Filter) }
    function Add-CIPPAzDataTableEntity { param($TableName, $Entity, [switch]$Force) }
    function Remove-CIPPAzDataTableEntity { param($TableName, $Entity, [switch]$Force) }
    function Get-CIPPTenantPartitionKey { param($TenantFilter) [pscustomobject]@{ Primary = 'g1' } }
    function Get-Tenants { param([switch]$IncludeErrors) }
    function Get-CIPPAccountMonitorTenant { }
    function Write-LogMessage { param($message, $API, $headers, $tenant, $sev, $LogData) }
    function Get-CippException { param($Exception) [pscustomobject]@{ NormalizedError = $Exception.Exception.Message } }
    $script:Rules = Get-Content -Raw (Join-Path $RepoRoot 'Config/AccountMonitorRules.json') | ConvertFrom-Json
    foreach ($Name in 'Invoke-ExecAccountMonitorSettings', 'Invoke-ListAccountMonitorDetections', 'Invoke-ListAccountMonitorFindings', 'Invoke-ListAccountMonitorStatus', 'Invoke-ExecAccountMonitorCollection') {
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
        Mock Add-CIPPAzDataTableEntity { $script:Saved = $Entity }
        Mock Write-LogMessage { }
    }

    It 'returns empty settings and the levels to choose from before anything is saved' {
        $Response = Invoke-ExecAccountMonitorSettings -Request (New-Request -Query @{ List = 'true' }) -TriggerMetadata $null

        $Response.StatusCode | Should -Be 200
        $Response.Body.Results.IncludedTenants.Count | Should -Be 0
        $Response.Body.Results.RemediateLevel | Should -Be ''
        $Response.Body.Results.Levels | Should -Be @('Low', 'Medium', 'High', 'Critical')
        $Response.Body.Results.AlertDestinations | Should -Be @('Email', 'Webhook', 'PSA')
        $Response.Body.Results.AlertWhenBehind | Should -BeFalse
        $Response.Body.Results.Rules.Count | Should -Be 15
        @($Response.Body.Results.Rules.Enabled) | Should -Not -Contain $false
        @($Response.Body.Results.Rules.Id) | Should -Not -Contain 'MailboxChange'
        $Response.Body.Results.Rules[0].Label | Should -Not -BeNullOrEmpty
        Should -Invoke Add-CIPPAzDataTableEntity -Times 0 -Exactly
    }

    It 'saves the settings and returns them as they were entered' {
        $Body = [pscustomobject]@{
            IncludedTenants   = @([pscustomobject]@{ value = 'g1'; label = 'Contoso'; addedFields = @{ x = 1 } }, [pscustomobject]@{ value = 'grp1'; label = 'Gold'; type = 'Group' })
            ExcludedTenants   = @()
            CaseLevel         = [pscustomobject]@{ value = 'Medium'; label = 'Medium' }
            RemediateLevel    = ''
            ProtectedAccounts = @([pscustomobject]@{ value = ' breakglass@contoso.com '; label = 'x' }, 'svc@contoso.com')
            AlertDestinations = @([pscustomobject]@{ value = 'PSA'; label = 'PSA' }, [pscustomobject]@{ value = 'Fax'; label = 'Fax' })
            AlertWhenBehind   = $true
            DisabledRules     = @('ImpossibleTravel', 'NotARule')
        }
        $Response = Invoke-ExecAccountMonitorSettings -Request (New-Request -Body $Body) -TriggerMetadata $null

        $Response.StatusCode | Should -Be 200
        $script:Saved.PartitionKey | Should -Be 'AccountMonitor'
        $script:Saved.RowKey | Should -Be 'Config'
        $script:Saved.CaseLevel | Should -Be 'Medium'
        $script:Saved.RemediateLevel | Should -Be ''
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Info' -and $tenant -eq 'Global' }

        $script:Stored = [pscustomobject]$script:Saved
        $Read = (Invoke-ExecAccountMonitorSettings -Request (New-Request -Query @{ List = 'true' }) -TriggerMetadata $null).Body.Results
        @($Read.IncludedTenants.value) | Should -Be @('g1', 'grp1')
        $Read.IncludedTenants[1].type | Should -Be 'Group'
        $Read.ExcludedTenants.Count | Should -Be 0
        @($Read.ProtectedAccounts) | Should -Be @('breakglass@contoso.com', 'svc@contoso.com')
        @($Read.AlertDestinations) | Should -Be @('PSA')
        $Read.AlertWhenBehind | Should -BeTrue
        @(@($Read.Rules).Where({ -not $_.Enabled }).Id) | Should -Be @('ImpossibleTravel')
    }

    It 'refuses a level that does not exist' {
        $Response = Invoke-ExecAccountMonitorSettings -Request (New-Request -Body ([pscustomobject]@{ RemediateLevel = 'Extreme' })) -TriggerMetadata $null

        $Response.StatusCode | Should -Be 400
        Should -Invoke Add-CIPPAzDataTableEntity -Times 0 -Exactly
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Warning' }
    }

    It 'returns 500 and logs an error when the settings cannot be stored' {
        Mock Add-CIPPAzDataTableEntity { throw 'table unavailable' }
        $Response = Invoke-ExecAccountMonitorSettings -Request (New-Request -Body ([pscustomobject]@{ CaseLevel = 'High' })) -TriggerMetadata $null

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
        Mock Get-CIPPAccountMonitorTenant {
            [pscustomobject]@{ customerId = 'g1'; defaultDomainName = 'contoso.com' }
            [pscustomobject]@{ customerId = 'g2'; defaultDomainName = 'fabrikam.com' }
            [pscustomobject]@{ customerId = 'g3'; defaultDomainName = 'tailspin.com' }
        }
        Mock Get-CIPPAzDataTableEntity {
            [pscustomobject]@{ PartitionKey = 'g1'; RowKey = 'Audit.AzureActiveDirectory'; Status = 'Active'; LastPoll = [datetime]::UtcNow.AddMinutes(-2).ToString('o'); LastEventAt = [datetime]::UtcNow.AddMinutes(-5).ToString('o') }
            [pscustomobject]@{ PartitionKey = 'g1'; RowKey = 'Audit.Exchange'; Status = 'Active'; LastPoll = [datetime]::UtcNow.AddHours(-3).ToString('o') }
            [pscustomobject]@{ PartitionKey = 'g2'; RowKey = 'Audit.Exchange'; Status = 'Failed'; Error = 'The service principal is disabled' }
            [pscustomobject]@{ PartitionKey = 'g2'; RowKey = 'Audit.AzureActiveDirectory'; Status = 'Disabled'; Error = 'Access denied' }
            [pscustomobject]@{ PartitionKey = 'g3'; RowKey = 'Audit.Exchange'; Status = 'Active'; LastPoll = [datetime]::UtcNow.AddMinutes(-2).ToString('o') }
            [pscustomobject]@{ PartitionKey = 'g3'; RowKey = 'Paused' }
            [pscustomobject]@{ PartitionKey = 'gone'; RowKey = 'Audit.Exchange'; Status = 'Active' }
        }
    }

    It 'lists the logs of the monitored tenants, with a status in plain words' {
        $Response = Invoke-ListAccountMonitorStatus -Request (New-Request -Query @{ tenantFilter = 'AllTenants' }) -TriggerMetadata $null

        $Response.StatusCode | Should -Be 200
        @($Response.Body.Status) | Should -Be @('Healthy', 'Behind', 'Failed', 'Disabled due to errors', 'Paused')
        $Response.Body[0].Tenant | Should -Be 'contoso.com'
        $Response.Body[0].Logs | Should -Be 'Sign-ins and directory changes'
        $Response.Body[0].LastActivity | Should -Not -BeNullOrEmpty
        $Response.Body[0].LastCollected | Should -Not -BeNullOrEmpty
        $Response.Body[2].Error | Should -Be 'The service principal is disabled'
    }

    It 'narrows to the selected tenant' {
        $Response = Invoke-ListAccountMonitorStatus -Request (New-Request -Query @{ tenantFilter = 'fabrikam.com' }) -TriggerMetadata $null

        @($Response.Body.Tenant | Select-Object -Unique) | Should -Be @('fabrikam.com')
        $Response.Body.Count | Should -Be 2
    }
}

Describe 'Invoke-ExecAccountMonitorCollection' {
    BeforeEach {
        $script:Written = [System.Collections.Generic.List[object]]::new()
        $script:Rows = @(
            [pscustomobject]@{ PartitionKey = 'g1'; RowKey = 'Paused' }
            [pscustomobject]@{ PartitionKey = 'g1'; RowKey = 'Audit.Exchange'; Status = 'Disabled'; Subscribed = $true; HighWater = '2026-12-10T09:00:00.0000000Z'; Recent = '["a"]'; Error = 'Access denied'; ErrorCount = 10; BehindAlertedAt = 'x' }
            [pscustomobject]@{ PartitionKey = 'g1'; RowKey = 'Audit.AzureActiveDirectory'; Status = 'Active'; Subscribed = $true }
        )
        Mock Get-CIPPAzDataTableEntity { $script:Rows }
        Mock Add-CIPPAzDataTableEntity { $script:Written.Add($Entity) }
        Mock Remove-CIPPAzDataTableEntity { }
        Mock Write-LogMessage { }
    }

    It 'pauses a tenant with its own row and logs it' {
        $Response = Invoke-ExecAccountMonitorCollection -Request (New-Request -Body ([pscustomobject]@{ tenantFilter = 'contoso.com'; Action = 'Pause' })) -TriggerMetadata $null

        $Response.StatusCode | Should -Be 200
        $script:Written[0].PartitionKey | Should -Be 'g1'
        $script:Written[0].RowKey | Should -Be 'Paused'
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Info' -and $tenant -eq 'contoso.com' }
    }

    It 'resumes a tenant: removes the pause, clears the error, keeps where collection stopped' {
        $Response = Invoke-ExecAccountMonitorCollection -Request (New-Request -Body ([pscustomobject]@{ tenantFilter = 'contoso.com'; Action = 'Resume' })) -TriggerMetadata $null

        $Response.StatusCode | Should -Be 200
        Should -Invoke Remove-CIPPAzDataTableEntity -Times 1 -Exactly -ParameterFilter { $Entity.RowKey -eq 'Paused' }
        $script:Written.Count | Should -Be 1
        $script:Written[0].RowKey | Should -Be 'Audit.Exchange'
        $script:Written[0].Status | Should -Be 'Stopped'
        $script:Written[0].HighWater | Should -Be '2026-12-10T09:00:00.0000000Z'
        $script:Written[0].Subscribed | Should -BeTrue
        $script:Written[0].ContainsKey('Error') | Should -BeFalse
        $script:Written[0].ContainsKey('BehindAlertedAt') | Should -BeFalse
    }

    It 'refuses an unknown action' {
        $Response = Invoke-ExecAccountMonitorCollection -Request (New-Request -Body ([pscustomobject]@{ tenantFilter = 'contoso.com'; Action = 'Delete' })) -TriggerMetadata $null

        $Response.StatusCode | Should -Be 400
        Should -Invoke Add-CIPPAzDataTableEntity -Times 0 -Exactly
    }

    It 'returns 500 and logs an error when the table cannot be written' {
        Mock Add-CIPPAzDataTableEntity { throw 'table unavailable' }
        $Response = Invoke-ExecAccountMonitorCollection -Request (New-Request -Body ([pscustomobject]@{ tenantFilter = 'contoso.com'; Action = 'Pause' })) -TriggerMetadata $null

        $Response.StatusCode | Should -Be 500
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Error' }
    }
}
