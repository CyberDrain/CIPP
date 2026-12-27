BeforeAll {
    $BackendRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $script:OriginalRoot = $env:CIPPRootPath
    $env:CIPPRootPath = $BackendRoot
    $script:Rules = Get-Content -Raw (Join-Path $BackendRoot 'Config/AccountMonitorRules.json') | ConvertFrom-Json
    . (Join-Path $BackendRoot 'Modules/CIPPCore/Public/AccountMonitor/Update-CIPPAccountMonitorDetection.ps1')
    . (Join-Path $BackendRoot 'Modules/CIPPCore/Public/AccountMonitor/Get-CIPPAccountMonitorRules.ps1')

    function Get-CIPPTable { param($TableName) @{ Name = $TableName } }
    function Get-CIPPAzDataTableEntity { param($Name, $Filter, $Property) }
    function Add-CIPPAzDataTableEntity { param($Name, $Entity, [switch]$Force) }
    function Remove-CIPPAzDataTableEntity { param($Name, $Entity, [switch]$Force) }
    function Get-CIPPTenantPartitionKey { param($TenantFilter) [pscustomobject]@{ Primary = $TenantFilter; All = @($TenantFilter, 'contoso.com') } }
    function New-GraphGetRequest { param($uri, $tenantid, $AsApp) }
    function New-CIPPBecRunRequest { param($TenantFilter, $UserId, $UserPrincipalName, $RequestedBy) }
    function Start-CIPPOrchestrator { param($InputObject) }
    function Invoke-CIPPBecContainment { param($TenantFilter, $UserId, $UserPrincipalName, $CaseId, [switch]$Confirmed, [switch]$Redacted, $Headers, $APIName) }
    function Send-CIPPAccountMonitorAlert { param($TenantFilter, $Detection, $Destinations, $Labels) }
    function Write-LogMessage { param($API, $tenant, $message, $LogData, $sev) }
    function Get-CippException { param($Exception) }

    $script:Weights = $script:Rules.weights
    $script:Now = [datetimeoffset]::UtcNow.ToUnixTimeSeconds()
    $script:Hit = {
        param($Rule, $MinutesAgo = 10, [bool]$Learning = $false, $Upn = 'adele@contoso.com', $UserId = 'u1')
        $Time = $script:Now - $MinutesAgo * 60
        [pscustomobject]@{ RowKey = ('{0:D10}_{1}_{2}' -f $Time, [guid]::NewGuid(), $Rule); Rule = $Rule; UserPrincipalName = $Upn; UserId = $UserId; EventTime = $Time; Weight = [int]$script:Weights.$Rule; Learning = $Learning }
    }
    # -New: the hits this poll wrote; -Earlier: hits already in the table
    $script:Run = {
        param($New, $Earlier = @())
        $script:HitRows = @($Earlier) + @($New)
        Update-CIPPAccountMonitorDetection -TenantFilter 'contoso.com' -CustomerId 'g1' -Hits @($New) -Settings $script:Settings
    }
}

AfterAll {
    $env:CIPPRootPath = $script:OriginalRoot
}

Describe 'Update-CIPPAccountMonitorDetection' {
    BeforeEach {
        $script:Saved = [System.Collections.Generic.List[object]]::new()
        $script:HitRows = @()
        $script:Detections = @()
        $script:Settings = $null
        $script:Exclusions = @()
        Mock Get-CIPPAzDataTableEntity {
            switch ($Name) {
                'AccountMonitorHits' { if ($Filter -like '*RowKey ge*') { $script:HitRows } else { @($script:HitRows).Where({ $_.EventTime -lt $script:Now - 30 * 86400 }) } }
                'AccountMonitorDetections' { $script:Detections }
                'Settings' { $script:Settings }
                'AuditLogUserExclusions' { if ($Filter -like "*'contoso.com'*") { $script:Exclusions } }
            }
        }
        Mock Add-CIPPAzDataTableEntity { foreach ($Row in @($Entity)) { $script:Saved.Add($Row) } }
        Mock Remove-CIPPAzDataTableEntity { }
        Mock New-GraphGetRequest { [pscustomobject]@{ id = 'looked-up' } }
        Mock New-CIPPBecRunRequest { [pscustomobject]@{ CaseId = 'case-1'; InputObject = [pscustomobject]@{ OrchestratorName = 'BECRun_case-1' } } }
        Mock Start-CIPPOrchestrator { }
        Mock Invoke-CIPPBecContainment { [pscustomobject]@{ Action = 'RevokeSessions'; Target = 'adele@contoso.com'; state = 'success'; resultText = 'Revoked sessions'; copyField = 'secret' } }
        Mock Send-CIPPAccountMonitorAlert { }
        Mock Write-LogMessage { }
    }

    It 'keeps no detection for a score below the lowest level' {
        $script:Weights.AdminRoleAdded | Should -BeLessThan $script:Rules.levels.Medium
        & $script:Run @(& $script:Hit 'MailboxChange')

        $script:Saved.Count | Should -Be 0
    }

    It 'adds the weights of different rules into a level, counting a repeated rule once' {
        & $script:Run @((& $script:Hit 'SessionReuse' 30), (& $script:Hit 'RiskyAddress' 20), (& $script:Hit 'RiskyAddress' 10))

        $script:Saved.Count | Should -Be 1
        $script:Saved[0].Score | Should -Be ($script:Weights.SessionReuse + $script:Weights.RiskyAddress)
        $script:Saved[0].Level | Should -Be 'Medium'
        $script:Saved[0].PartitionKey | Should -Be 'g1'
        $script:Saved[0].RowKey | Should -Be ('adele@contoso.com|{0:D10}' -f ($script:Now - 1800))
        (@($script:Saved[0].Rules | ConvertFrom-Json).Where({ $_.Rule -eq 'RiskyAddress' })[0]).Count | Should -Be 2
    }

    It 'lists hits on a baseline still being learned without adding their points' {
        & $script:Run @((& $script:Hit 'RiskyAddress' 20 $true), (& $script:Hit 'NewCountryAndNetwork' 10 $true))
        $script:Saved.Count | Should -Be 0

        & $script:Run @((& $script:Hit 'RiskyAddress' 20 $true), (& $script:Hit 'SprayThenSuccess' 10))
        $script:Saved[0].Score | Should -Be $script:Weights.SprayThenSuccess
        @(($script:Saved[0].Rules | ConvertFrom-Json).Rule | Sort-Object) | Should -Be @('RiskyAddress', 'SprayThenSuccess')
    }

    It 'flags no account on one weak rule alone, however often it fires' {
        & $script:Run @((& $script:Hit 'SessionReuse' 30), (& $script:Hit 'SessionReuse' 20))
        $script:Saved.Count | Should -Be 0

        & $script:Run @((& $script:Hit 'RiskyAddress' 20 $true), (& $script:Hit 'SessionReuse' 10))
        $script:Saved.Count | Should -Be 0
    }

    It 'flags an account on one strong rule alone: <_>' -ForEach 'SprayThenSuccess', 'SuspiciousInboxRule', 'ExternalForwarding', 'RiskyConsent', 'RogueAppConsent', 'AdminRoleAdded', 'RiskyTransportRule' {
        & $script:Run @(& $script:Hit $_)

        $script:Saved[0].Score | Should -Be $script:Weights.$_
        $script:Saved[0].Level | Should -Not -BeNullOrEmpty
    }

    It 'adds <Rule> when <Signal> follows a flagged sign-in' -ForEach @(
        @{ Signal = 'MfaRegistered'; Rule = 'MfaAfterFlaggedSignIn' }
        @{ Signal = 'MailboxChange'; Rule = 'MailboxChangeAfterFlaggedSignIn' }
    ) {
        & $script:Run @(& $script:Hit $Signal 10) @(& $script:Hit 'SessionReuse' 60)

        $script:Saved[0].Score | Should -Be ($script:Weights.SessionReuse + $script:Weights.$Rule)
        @($script:Saved[0].Rules | ConvertFrom-Json).Rule | Should -Contain $Rule
    }

    It 'ignores a sign-in method registered before the flagged sign-in' {
        & $script:Run @(& $script:Hit 'SprayThenSuccess' 10) @(& $script:Hit 'MfaRegistered' 60)

        $script:Saved[0].Score | Should -Be $script:Weights.SprayThenSuccess
    }

    It 'scores an open detection again when a late event arrives, keeping its case' {
        $First = & $script:Hit 'SessionReuse' 600
        $script:Detections = @([pscustomobject]@{ Start = $First.EventTime; UserId = 'u1'; CaseId = 'case-0'; Remediation = ''; RemediatedAt = '' })
        & $script:Run @(& $script:Hit 'SuspiciousInboxRule' 660) @($First)

        $script:Saved.Count | Should -Be 1
        $script:Saved[0].RowKey | Should -Be ('adele@contoso.com|{0:D10}' -f $First.EventTime)
        $script:Saved[0].Score | Should -Be ($script:Weights.SessionReuse + $script:Weights.SuspiciousInboxRule)
        $script:Saved[0].CaseId | Should -Be 'case-0'
    }

    It 'opens a new detection for a hit more than a window after the last one' {
        $Old = & $script:Hit 'SessionReuse' (26 * 60)
        $script:Detections = @([pscustomobject]@{ Start = $Old.EventTime; UserId = 'u1'; CaseId = ''; Remediation = ''; RemediatedAt = '' })
        & $script:Run @(& $script:Hit 'SprayThenSuccess' 5) @($Old)

        $script:Saved.Count | Should -Be 1
        $script:Saved[0].Start | Should -Be ($script:Now - 300)
        $script:Saved[0].Score | Should -Be $script:Weights.SprayThenSuccess
    }

    It 'keeps accounts apart' {
        & $script:Run @((& $script:Hit 'SuspiciousInboxRule' 20), (& $script:Hit 'SprayThenSuccess' 10 $false 'megan@contoso.com' 'u2'))

        @($script:Saved.UserPrincipalName | Sort-Object) | Should -Be @('adele@contoso.com', 'megan@contoso.com')
    }

    It 'takes no action until a level is chosen' {
        & $script:Run @((& $script:Hit 'SessionReuse' 30), (& $script:Hit 'SprayThenSuccess' 20), (& $script:Hit 'RogueAppConsent' 10))

        $script:Saved[0].Level | Should -Be 'Critical'
        Should -Invoke New-CIPPBecRunRequest -Times 0 -Exactly
        Should -Invoke Invoke-CIPPBecContainment -Times 0 -Exactly
    }

    It 'starts a BEC case once at the chosen level, without remediation' {
        $script:Settings = [pscustomobject]@{ CaseLevel = 'Medium' }
        & $script:Run @((& $script:Hit 'SessionReuse' 30), (& $script:Hit 'RiskyAddress' 20))

        Should -Invoke New-CIPPBecRunRequest -Times 1 -Exactly -ParameterFilter { $UserId -eq 'u1' -and $UserPrincipalName -eq 'adele@contoso.com' }
        Should -Invoke Start-CIPPOrchestrator -Times 1 -Exactly -ParameterFilter { $InputObject.Priority -eq 3 }
        Should -Invoke Invoke-CIPPBecContainment -Times 0 -Exactly
        $script:Saved[0].CaseId | Should -Be 'case-1'

        $script:Detections = @([pscustomobject]$script:Saved[0])
        & $script:Run @(& $script:Hit 'RiskyTransportRule' 5) $script:HitRows
        Should -Invoke New-CIPPBecRunRequest -Times 1 -Exactly
    }

    It 'does not start a case below the chosen level' {
        $script:Settings = [pscustomobject]@{ CaseLevel = 'High' }
        & $script:Run @((& $script:Hit 'SessionReuse' 30), (& $script:Hit 'RiskyAddress' 20))

        Should -Invoke New-CIPPBecRunRequest -Times 0 -Exactly
    }

    It 'looks the account up when only its name is known' {
        $script:Settings = [pscustomobject]@{ CaseLevel = 'Low' }
        & $script:Run @(& $script:Hit 'SuspiciousInboxRule' 10 $false 'adele@contoso.com' '')

        Should -Invoke New-CIPPBecRunRequest -Times 1 -Exactly -ParameterFilter { $UserId -eq 'looked-up' }
        $script:Saved[0].UserId | Should -Be 'looked-up'
    }

    It 'stores the account id even when no case is started, so one can be started by hand' {
        & $script:Run @(& $script:Hit 'SuspiciousInboxRule' 10 $false 'adele@contoso.com' '')

        $script:Saved[0].UserId | Should -Be 'looked-up'
        Should -Invoke New-CIPPBecRunRequest -Times 0 -Exactly
    }

    It 'remediates an account that no protected entry matches' {
        $script:Settings = [pscustomobject]@{ RemediateLevel = 'Medium'; ProtectedAccounts = '["svc-*@contoso.com","adele@fabrikam.com"]' }
        & $script:Run @((& $script:Hit 'SessionReuse' 30), (& $script:Hit 'RiskyAddress' 20))

        Should -Invoke Invoke-CIPPBecContainment -Times 1 -Exactly
    }

    It 'starts a case and remediates once at the remediation level, and records each action' {
        $script:Settings = [pscustomobject]@{ CaseLevel = 'High'; RemediateLevel = 'Medium' }
        & $script:Run @((& $script:Hit 'SessionReuse' 30), (& $script:Hit 'RiskyAddress' 20))

        Should -Invoke New-CIPPBecRunRequest -Times 1 -Exactly
        Should -Invoke Invoke-CIPPBecContainment -Times 1 -Exactly -ParameterFilter { $Confirmed -and $Redacted -and $CaseId -eq 'case-1' -and $UserId -eq 'u1' }
        $Recorded = $script:Saved[0].Remediation | ConvertFrom-Json
        $Recorded.Action | Should -Be 'RevokeSessions'
        $Recorded.state | Should -Be 'success'
        $script:Saved[0].Remediation | Should -Not -Match 'secret'
        $script:Saved[0].RemediatedAt | Should -Not -BeNullOrEmpty

        $script:Detections = @([pscustomobject]$script:Saved[0])
        & $script:Run @(& $script:Hit 'RiskyTransportRule' 5) $script:HitRows
        Should -Invoke Invoke-CIPPBecContainment -Times 1 -Exactly
    }

    It 'never remediates an account on <Name>' -ForEach @(
        @{ Name = 'the exclusion list'; Exclusions = @([pscustomobject]@{ RowKey = 'Adele@contoso.com' }); Protected = $null }
        @{ Name = 'the protected accounts list'; Exclusions = @(); Protected = '["u1"]' }
        @{ Name = 'the protected accounts list by wildcard'; Exclusions = @(); Protected = '["svc-*@fabrikam.com","ad*@contoso.com"]' }
    ) {
        $script:Exclusions = $Exclusions
        $script:Settings = [pscustomobject]@{ RemediateLevel = 'Medium'; ProtectedAccounts = $Protected }
        & $script:Run @((& $script:Hit 'SessionReuse' 30), (& $script:Hit 'RiskyAddress' 20))

        Should -Invoke Invoke-CIPPBecContainment -Times 0 -Exactly
        Should -Invoke New-CIPPBecRunRequest -Times 1 -Exactly
        ($script:Saved[0].Remediation | ConvertFrom-Json).state | Should -Be 'skipped'
    }

    It 'records a failed remediation and does not try again' {
        $script:Settings = [pscustomobject]@{ RemediateLevel = 'Medium' }
        Mock Invoke-CIPPBecContainment { throw 'Graph unavailable' }
        & $script:Run @((& $script:Hit 'SessionReuse' 30), (& $script:Hit 'RiskyAddress' 20))

        ($script:Saved[0].Remediation | ConvertFrom-Json).state | Should -Be 'failed'
        $script:Saved[0].RemediatedAt | Should -Not -BeNullOrEmpty
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Error' }
    }

    It 'sends one alert per detection, after the actions it reports' {
        $script:Settings = [pscustomobject]@{ RemediateLevel = 'Medium'; AlertDestinations = '["Email"]' }
        & $script:Run @((& $script:Hit 'SessionReuse' 30), (& $script:Hit 'RiskyAddress' 20))

        Should -Invoke Send-CIPPAccountMonitorAlert -Times 1 -Exactly -ParameterFilter { $Detection.CaseId -eq 'case-1' -and $Detection.Remediation -match 'RevokeSessions' -and $Detection.Level -eq 'Medium' }
        $script:Saved[0].AlertedAt | Should -Not -BeNullOrEmpty

        $script:Detections = @([pscustomobject]$script:Saved[0])
        & $script:Run @(& $script:Hit 'RiskyTransportRule' 5) $script:HitRows
        $script:Saved[1].Level | Should -Be 'High'
        Should -Invoke Send-CIPPAccountMonitorAlert -Times 1 -Exactly
    }

    It 'sends the alert to the destinations from the settings, and to none when none is chosen' {
        $script:Settings = [pscustomobject]@{ AlertDestinations = '["Webhook"]'; AlertOnAnyFlag = $true }
        & $script:Run @((& $script:Hit 'SessionReuse' 30), (& $script:Hit 'RiskyAddress' 20))
        Should -Invoke Send-CIPPAccountMonitorAlert -Times 1 -Exactly -ParameterFilter { @($Destinations) -join ',' -eq 'Webhook' }

        $script:Settings = [pscustomobject]@{ AlertDestinations = '[]'; AlertOnAnyFlag = $true }
        & $script:Run @((& $script:Hit 'SessionReuse' 30 $false 'megan@contoso.com' 'u2'), (& $script:Hit 'RiskyAddress' 20 $false 'megan@contoso.com' 'u2'))
        Should -Invoke Send-CIPPAccountMonitorAlert -Times 1 -Exactly
    }

    It 'waits with the alert until a case or remediation starts, unless alerts are wanted for any flagged account' {
        $script:Settings = [pscustomobject]@{ CaseLevel = 'High'; AlertDestinations = '["Email"]' }
        & $script:Run @((& $script:Hit 'SessionReuse' 30), (& $script:Hit 'RiskyAddress' 20))
        $script:Saved[0].Level | Should -Be 'Medium'
        $script:Saved[0].AlertedAt | Should -BeNullOrEmpty
        Should -Invoke Send-CIPPAccountMonitorAlert -Times 0 -Exactly

        $script:Detections = @([pscustomobject]$script:Saved[0])
        & $script:Run @(& $script:Hit 'RiskyTransportRule' 5) $script:HitRows
        $script:Saved[1].Level | Should -Be 'High'
        Should -Invoke Send-CIPPAccountMonitorAlert -Times 1 -Exactly

        $script:Settings = [pscustomobject]@{ CaseLevel = 'High'; AlertDestinations = '["Email"]'; AlertOnAnyFlag = $true }
        & $script:Run @((& $script:Hit 'SessionReuse' 30 $false 'megan@contoso.com' 'u2'), (& $script:Hit 'RiskyAddress' 20 $false 'megan@contoso.com' 'u2'))
        Should -Invoke Send-CIPPAccountMonitorAlert -Times 2 -Exactly
    }

    It 'leaves out a follow-up rule that is switched off' {
        $script:Settings = [pscustomobject]@{ DisabledRules = '["MfaAfterFlaggedSignIn"]' }
        & $script:Run @(& $script:Hit 'MfaRegistered' 10) @(& $script:Hit 'SprayThenSuccess' 60)

        $script:Saved[0].Score | Should -Be $script:Weights.SprayThenSuccess
    }

    It 'leaves old hits to the table cleanup instead of querying for them on every run' {
        $Old = & $script:Hit 'SessionReuse' (40 * 24 * 60)
        & $script:Run @(& $script:Hit 'SessionReuse' 10) @($Old)

        Should -Invoke Remove-CIPPAzDataTableEntity -Times 0 -Exactly
        Should -Invoke Get-CIPPAzDataTableEntity -Times 1 -Exactly -ParameterFilter { $Name -eq 'AccountMonitorHits' }
    }

    It 'does not look up detections for an account with only unweighted hits' {
        & $script:Run @((& $script:Hit 'MailboxChange' 10), (& $script:Hit 'MfaRegistered' 5))

        Should -Invoke Get-CIPPAzDataTableEntity -Times 0 -Exactly -ParameterFilter { $Name -eq 'AccountMonitorDetections' }
        @($script:Saved).Count | Should -Be 0
    }
}
