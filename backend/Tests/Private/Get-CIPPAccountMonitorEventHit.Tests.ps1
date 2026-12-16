BeforeDiscovery {
    $BackendRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $Fixtures = Get-Content -Raw (Join-Path $BackendRoot 'Tests/Fixtures/AccountMonitor/Events.json') | ConvertFrom-Json
    $Cases = foreach ($Fixture in $Fixtures) { @{ Name = $Fixture.Name; Expect = @($Fixture.Expect); ExpectUser = $Fixture.ExpectUser; Record = $Fixture.Record } }
}

BeforeAll {
    $BackendRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $script:OriginalRoot = $env:CIPPRootPath
    $env:CIPPRootPath = $BackendRoot
    $script:Rules = Get-Content -Raw (Join-Path $BackendRoot 'Config/AccountMonitorRules.json') | ConvertFrom-Json
    . (Join-Path $BackendRoot 'Modules/CIPPCore/Public/AccountMonitor/Get-CIPPAccountMonitorEventHit.ps1')
    . (Join-Path $BackendRoot 'Modules/CIPPCore/Public/BEC/Get-CIPPBecHeuristics.ps1')

    $script:Covered = @((Get-Content -Raw (Join-Path $BackendRoot 'Tests/Fixtures/AccountMonitor/Events.json') | ConvertFrom-Json).Expect)
    $script:Check = {
        param($Record)
        $Rogue = [pscustomobject]@{ Apps = @{ 'rogue000-0000-0000-0000-00000000bad1' = [pscustomobject]@{ Name = 'Rogue App' } } }
        @(Get-CIPPAccountMonitorEventHit -Records @($Record) -Rules $script:Rules -Heuristics (Get-CIPPBecHeuristics) -RogueApps $Rogue)
    }
}

AfterAll {
    $env:CIPPRootPath = $script:OriginalRoot
}

Describe 'Get-CIPPAccountMonitorEventHit' {
    It 'finds <Expect> for: <Name>' -ForEach $Cases {
        $Hits = & $script:Check $Record

        @($Hits.Rule | Sort-Object) | Should -Be @($Expect | Sort-Object)
        foreach ($Hit in $Hits) {
            $Hit.EventId | Should -Be $Record.Id
            $Hit.UserPrincipalName | Should -Be $(if ($ExpectUser) { $ExpectUser } else { $Record.UserId.ToLowerInvariant() })
        }
    }

    It 'has a fixture for <_>' -ForEach 'SuspiciousInboxRule', 'ExternalForwarding', 'RiskyConsent', 'RogueAppConsent', 'AppCredentialAdded', 'AdminRoleAdded', 'RiskyTransportRule', 'MfaRegistered', 'MailboxChange' {
        $_ | Should -BeIn $script:Covered
    }

    It 'says why an inbox rule is suspicious without keeping what the user typed' {
        $Record = [pscustomobject]@{
            Id = 'e1'; CreationTime = '2026-12-10T09:00:00'; Workload = 'Exchange'; Operation = 'New-InboxRule'; UserId = 'adele@contoso.com'
            Parameters = @(@{ Name = 'Name'; Value = 'zz hide' }, @{ Name = 'SubjectContainsWords'; Value = 'wire transfer' }, @{ Name = 'ForwardTo'; Value = 'drop@evil.example' })
        }
        $Hit = (& $script:Check $Record).Where({ $_.Rule -eq 'SuspiciousInboxRule' })[0]

        $Hit.Details.Reasons.Count | Should -Be 2
        ($Hit.Details | ConvertTo-Json -Depth 3) | Should -Not -Match 'zz hide|wire transfer'
    }

    It 'reports where mail is forwarded to' {
        $Record = [pscustomobject]@{
            Id = 'e2'; CreationTime = '2026-12-10T09:00:00'; Workload = 'Exchange'; Operation = 'Set-Mailbox'; UserId = 'adele@contoso.com'
            Parameters = @(@{ Name = 'ForwardingSmtpAddress'; Value = 'smtp:Drop@Evil.Example' })
        }
        $Hit = (& $script:Check $Record).Where({ $_.Rule -eq 'ExternalForwarding' })[0]

        $Hit.Details.Domain | Should -Be 'evil.example'
    }
}
