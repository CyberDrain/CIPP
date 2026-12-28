# Pester tests for Get-CIPPAlertUserReportedPhishing
# Outlook reports are read from the audit log, only phishing reports alert, and an unfinished search never reads as clear.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    # Resolve by name under Modules/ so the test survives the function moving between modules.
    $AlertPath = Get-ChildItem -Path (Join-Path $RepoRoot 'Modules') -Recurse -Filter 'Get-CIPPAlertUserReportedPhishing.ps1' -File -ErrorAction SilentlyContinue |
        Select-Object -First 1 -ExpandProperty FullName
    if (-not $AlertPath) { throw 'Could not locate Get-CIPPAlertUserReportedPhishing.ps1 under Modules/' }

    function Search-CIPPBecAuditLog { param($TenantFilter, $StartDate, $EndDate, $RecordType, [string[]]$Operations) }
    function Get-CippTable { param($tablename) @{ TableName = $tablename } }
    function Get-CIPPAzDataTableEntity { param($TableName, $Filter) [pscustomobject]@{ Value = 'cipp.contoso.com' } }
    function Write-AlertTrace { param($cmdletName, $tenantFilter, $data) }
    function Write-AlertMessage { param($tenant, $message, $LogData) }
    function Get-CippException { param($Exception) @{ NormalizedError = $Exception.Exception.Message } }

    . $AlertPath

    function New-Report {
        param([string]$Id, $Type = 1, [string]$Operation = 'UserSubmission')
        [pscustomobject]@{
            Operation = $Operation
            AuditData = [pscustomobject]@{
                SubmissionId      = $Id
                SubmissionType    = $Type
                SubmissionState   = 'Rescaned'
                CreationTime      = [datetime]'2026-01-05T10:15:00'
                MessageDate       = [datetime]'2026-01-05T09:00:00'
                UserId            = 'reporter@contoso.com'
                P1Sender          = 'bounce@evil.example'
                P2Sender          = 'attacker@evil.example'
                Subject           = 'Reset your password now'
                InternetMessageId = "<$Id@evil.example>"
                RescanResult      = [pscustomobject]@{ RescanVerdict = 'Phish' }
            }
        }
    }
}

Describe 'Get-CIPPAlertUserReportedPhishing' {
    BeforeEach {
        $script:Records = @()
        $script:Traced = $null
        $script:AlertMessage = $null

        Mock Search-CIPPBecAuditLog { [pscustomobject]@{ Records = $script:Records; Complete = $true; Cap = $null } }
        Mock Write-AlertTrace { $script:Traced = @($data) }
        Mock Write-AlertMessage { $script:AlertMessage = $message }
    }

    It 'alerts on a message reported as phishing, keyed by its submission' {
        $script:Records = @(New-Report -Id 'phish-1')

        Get-CIPPAlertUserReportedPhishing -TenantFilter 'contoso.onmicrosoft.com'

        $Traced.Count | Should -Be 1
        $Traced[0].Id | Should -Be 'phish-1'
        $Traced[0].ReportedBy | Should -Be 'reporter@contoso.com'
        $Traced[0].ResultCategory | Should -Be 'Phish'
        $Traced[0].ReportedAt | Should -Be '2026-01-05T10:15:00Z'
        $Traced[0].UserReportedViewUrl | Should -Be 'https://cipp.contoso.com/email/administration/quarantine/user-reported?tenantFilter=contoso.onmicrosoft.com'
    }

    It 'stores nothing that identifies the reported email' {
        $script:Records = @(New-Report -Id 'phish-1')

        Get-CIPPAlertUserReportedPhishing -TenantFilter 'contoso.onmicrosoft.com'

        $Traced[0] | ConvertTo-Json | Should -Not -Match 'evil\.example|Reset your password'
    }

    It 'falls back to the audit record id when a report has no submission id' {
        $script:Records = @((New-Report -Id 'a'), (New-Report -Id 'b'))
        foreach ($Record in $script:Records) {
            $Record.AuditData | Add-Member -NotePropertyName Id -NotePropertyValue "audit-$($Record.AuditData.SubmissionId)"
            $Record.AuditData.SubmissionId = $null
        }

        Get-CIPPAlertUserReportedPhishing -TenantFilter 'contoso.onmicrosoft.com'

        $Traced.Id | Should -Be @('audit-a', 'audit-b')
    }

    It 'leaves out junk and not junk reports, and keeps a type it does not know' {
        $script:Records = @(
            New-Report -Id 'junk' -Type 0
            New-Report -Id 'not-junk' -Type 3
            New-Report -Id 'unknown' -Type 7
        )

        Get-CIPPAlertUserReportedPhishing -TenantFilter 'contoso.onmicrosoft.com'

        $Traced.Id | Should -Be @('unknown')
    }

    It 'leaves out a reported phishing simulation, whichever of its two records comes first' {
        $script:Records = @(
            New-Report -Id 'sim-1'
            New-Report -Id 'sim-1' -Operation 'AttackSimUserSubmission'
            New-Report -Id 'sim-2' -Operation 'AttackSimUserSubmission'
            New-Report -Id 'sim-2'
            New-Report -Id 'real'
        )

        Get-CIPPAlertUserReportedPhishing -TenantFilter 'contoso.onmicrosoft.com'

        $Traced.Id | Should -Be @('real')
    }

    It 'reports a submission once when the audit log holds it twice' {
        $script:Records = @((New-Report -Id 'phish-1'), (New-Report -Id 'phish-1'))

        Get-CIPPAlertUserReportedPhishing -TenantFilter 'contoso.onmicrosoft.com'

        $Traced.Id | Should -Be @('phish-1')
    }

    It 'reports an empty result when nothing was reported' {
        Get-CIPPAlertUserReportedPhishing -TenantFilter 'contoso.onmicrosoft.com'

        Should -Invoke Write-AlertTrace -Times 1 -Exactly -ParameterFilter { -not $data }
        Should -Invoke Write-AlertMessage -Times 0 -Exactly
    }

    It 'looks back <Expected> hours, two more for late reports, when HoursBack is <HoursBack>' -ForEach @(
        @{ HoursBack = $null; Expected = 26 }
        @{ HoursBack = '6'; Expected = 8 }
    ) {
        Get-CIPPAlertUserReportedPhishing -TenantFilter 'contoso.onmicrosoft.com' -InputValue ([pscustomobject]@{ HoursBack = $HoursBack })

        Should -Invoke Search-CIPPBecAuditLog -Times 1 -Exactly -ParameterFilter {
            ($EndDate - $StartDate).TotalHours -eq $Expected -and $EndDate.Kind -eq 'Utc' -and $RecordType -eq 'MailSubmission'
        }
    }

    It 'raises an alert message instead of an empty result when the search <Case>' -ForEach @(
        @{ Case = 'stops early'; Search = { [pscustomobject]@{ Records = @(); Complete = $false; Cap = 'stopped after 0 record(s) on a page error: Access denied' } } }
        @{ Case = 'throws'; Search = { throw 'Access denied' } }
        @{ Case = 'returns a record that cannot be read'; Expected = 'could not be read'; Search = { [pscustomobject]@{ Records = @((New-Report -Id 'phish-1'), [pscustomobject]@{ Operation = 'UserSubmission'; AuditData = $null }); Complete = $true; Cap = $null } } }
    ) {
        Mock Search-CIPPBecAuditLog $Search

        Get-CIPPAlertUserReportedPhishing -TenantFilter 'contoso.onmicrosoft.com'

        Should -Invoke Write-AlertTrace -Times 0 -Exactly
        $AlertMessage | Should -Match "contoso\.onmicrosoft\.com.*$($Expected ?? 'Access denied')"
    }
}
