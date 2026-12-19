# The offboarding report is handed to a customer: an action that failed shows why, an action that
# succeeded shows only its title (a succeeded step's message can hold a new password), and the
# deferred licence removal is never reported as done.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $Bin = Join-Path $RepoRoot 'Shared/CIPPSharp/bin'
    [void][System.Reflection.Assembly]::LoadFrom((Join-Path $Bin 'OfficeIMO.Core.dll'))
    [void][System.Reflection.Assembly]::LoadFrom((Join-Path $Bin 'OfficeIMO.Pdf.dll'))
    [void][System.Reflection.Assembly]::LoadFrom((Join-Path $Bin 'CIPPSharp.dll'))

    $Reporting = Get-ChildItem -Path (Join-Path $RepoRoot 'Modules') -Recurse -Directory -Filter 'Reporting' | Select-Object -First 1
    Get-ChildItem -Path $Reporting.FullName -Filter '*.ps1' | ForEach-Object { . $_.FullName }
    . (Get-ChildItem -Path (Join-Path $RepoRoot 'Modules') -Recurse -Filter 'ConvertTo-CippReportPdf.ps1' | Select-Object -First 1 -ExpandProperty FullName)
    function Get-CIPPBrandingSettings { @{ colour = '#F77F00' } }

    function New-Data($Steps, $Logs, $Status = 'succeeded') {
        @{ TenantName = 'Contoso'; DateFormat = 'D MMMM YYYY'; Username = 'megan@contoso.com'; CompletedOn = '2026-08-05T14:20:00Z'; Reference = 'Ticket 48213'; Steps = $Steps; Logs = $Logs; Status = $Status }
    }
}

Describe 'Build-CippOffboardingReportTree' {
    It 'sorts the steps into needs attention, scheduled and completed, and renders' {
        $r = Build-CippOffboardingReportTree -Data (New-Data @(
                [pscustomobject]@{ Title = 'Reset password'; Status = 'succeeded'; Message = 'Reset the password. New password: Hunter2!' }
                [pscustomobject]@{ Title = 'Disable sign in'; Status = 'failed'; Message = 'Failed to execute Set-CIPPSignInState : User is AD Sync enabled. Disable in the local AD.' }
                [pscustomobject]@{ Title = 'Remove licenses'; Status = 'succeeded'; Message = 'Scheduled license removal for megan@contoso.com.' }
                [pscustomobject]@{ Title = 'Notify via Email'; Kind = 'notify'; Status = 'failed'; Message = 'Could not send' }
            ) '[{"Results":"stored results"}]' 'failed')

        $Stats = @($r.Blocks.Where({ $_.type -eq 'scorecard' })[0].stats)
        "$($Stats.label -join ',')=$($Stats.value -join ',')" | Should -Be 'Completed,Scheduled,Needs attention=1,1,1'

        $Attention = @($r.Blocks.Where({ $_.title -eq 'Needs attention' })[0].rows)
        $Attention.action | Should -Be @('Disable sign in')
        $Attention.detail | Should -Be @('User is AD Sync enabled. Disable in the local AD.')
        @($r.Blocks.Where({ $_.title -eq 'Completed' })[0].items).text | Should -Be @('Reset password')
        @($r.Blocks.Where({ $_.title -eq 'Scheduled' })[0].items).label | Should -Be @('Remove licenses.')

        $Json = $r.Blocks | ConvertTo-Json -Depth 10
        $Json | Should -Not -Match 'Hunter2'
        $Json | Should -Not -Match 'Notify via Email'
        $Json | Should -Match 'Ticket 48213'
        $r.Variables.coverlabel | Should -Be 'User Offboarding'

        $Bytes = ConvertTo-CippReportPdf -Blocks $r.Blocks -Variables $r.Variables -TenantName 'Contoso' -ReportName 'Offboarding Report'
        [System.Text.Encoding]::ASCII.GetString($Bytes[0..4]) | Should -Be '%PDF-'
    }

    It 'never reports a OneDrive copy, or the licence step waiting for it, as completed' {
        $r = Build-CippOffboardingReportTree -Data (New-Data @(
                [pscustomobject]@{ Title = 'Copy OneDrive to user(s)'; Status = 'succeeded'; Message = 'Started OneDrive copy 1 of megan@contoso.com.' }
                [pscustomobject]@{ Title = 'Remove licenses (after the OneDrive copy completes)'; Status = 'succeeded'; Message = 'OneDrive copy is running.' }
            ))
        @($r.Blocks.Where({ $_.title -eq 'Scheduled' })[0].items).label | Should -Be @('Copy OneDrive to user(s).', 'Remove licenses.')
        $r.Blocks.Where({ $_.title -eq 'Completed' }).Count | Should -Be 0
    }

    It 'lists a step that never finished as needing attention' {
        $r = Build-CippOffboardingReportTree -Data (New-Data @(
                [pscustomobject]@{ Title = 'Remove manager'; Status = 'pending'; Message = 'Waiting to start' }
            ))
        @($r.Blocks.Where({ $_.title -eq 'Needs attention' })[0].rows).action | Should -Be @('Remove manager')
    }

    It 'says nothing needs attention when every action succeeded' {
        $r = Build-CippOffboardingReportTree -Data (New-Data @(
                [pscustomobject]@{ Title = 'Revoke all sessions'; Status = 'succeeded'; Message = 'Revoked' }
            ))
        $r.Blocks.Where({ $_.type -eq 'clearbox' })[0].title | Should -Be 'Nothing needs attention'
        $r.Blocks.Where({ $_.title -eq 'Needs attention' }).Count | Should -Be 0
    }

    It 'reports why a run that never reached its steps failed' {
        $r = Build-CippOffboardingReportTree -Data (New-Data @() 'The user megan@contoso.com does not exist.' 'failed')
        $Row = @($r.Blocks.Where({ $_.title -eq 'Needs attention' })[0].rows)
        $Row.detail | Should -Be @('The user megan@contoso.com does not exist.')
    }

    It 'does not give the all-clear when the run failed after every action succeeded' {
        $r = Build-CippOffboardingReportTree -Data (New-Data @(
                [pscustomobject]@{ Title = 'Revoke all sessions'; Status = 'succeeded'; Message = 'Revoked' }
            ) 'Failed to complete offboarding for megan@contoso.com : table unavailable' 'failed')
        @($r.Blocks.Where({ $_.title -eq 'Needs attention' })[0].rows).detail | Should -BeLike '*table unavailable'
        $r.Blocks.Where({ $_.type -eq 'clearbox' }).Count | Should -Be 0
    }

    It 'keeps a failed notification out of the report, and its stored results with it' {
        $r = Build-CippOffboardingReportTree -Data (New-Data @(
                [pscustomobject]@{ Title = 'Revoke all sessions'; Status = 'succeeded'; Message = 'Revoked' }
                [pscustomobject]@{ Title = 'Notify via Email'; Kind = 'notify'; Status = 'failed'; Message = 'Could not send' }
            ) '[{"Results":"stored results"}]' 'failed')
        $r.Blocks.Where({ $_.type -eq 'clearbox' }).Count | Should -Be 1
    }
}
