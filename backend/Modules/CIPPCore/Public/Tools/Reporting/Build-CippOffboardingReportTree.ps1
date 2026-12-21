function Build-CippOffboardingReportTree {
    <#
    .SYNOPSIS
        Compose the user offboarding report as a component tree.
    .DESCRIPTION
        Pure composition from one user's offboarding progress row. Returns @{ Blocks; Variables } for
        ConvertTo-CippReportPdf. Written for the customer: every action is listed by its title, and only
        an action that did not succeed shows the message it ended with.
    .PARAMETER Data
        TenantName, DateFormat, Username, CompletedOn, Reference, Steps[] (Title, Status, Message, Kind),
        Status (the run's overall status) and Logs (why a run failed outside its steps).
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][hashtable]$Data)

    $TenantName = [string]$Data.TenantName
    $Username = [string]$Data.Username
    $CompletedOn = ConvertTo-CippReportTime -Value $Data.CompletedOn
    $DateText = if ($CompletedOn) { Format-CippReportDate -Date $CompletedOn -DateFormat ([string]$Data.DateFormat) } else { 'an unknown date' }

    $Attention = [System.Collections.Generic.List[object]]::new()
    $Scheduled = [System.Collections.Generic.List[object]]::new()
    $Completed = [System.Collections.Generic.List[object]]::new()
    $AnyStepFailed = $false
    foreach ($Step in $Data.Steps) {
        if ($Step.Status -eq 'failed') { $AnyStepFailed = $true }
        if ($Step.Kind -eq 'notify') { continue }
        if ($Step.Status -ne 'succeeded') {
            # The step wrapper names the internal command it ran; the customer only needs what went wrong.
            $Attention.Add(@{ action = [string]$Step.Title; detail = (([string]$Step.Message) -replace '^Failed to execute \S+ : ', '') })
        } elseif ($Step.Title -like 'Remove licenses*') {
            # Both licence steps of Invoke-CIPPOffboardingJob only queue a later job that removes the licences.
            $Scheduled.Add(@{ label = 'Remove licenses.'; text = 'Removed by a separate job shortly after the other actions finish.' })
        } elseif ($Step.Title -like 'Copy OneDrive*') {
            # The copy step succeeds once SharePoint has accepted the copy, not when the files have arrived.
            $Scheduled.Add(@{ label = "$($Step.Title)."; text = 'The copy was started and runs in the background.' })
        } else {
            $Completed.Add(@{ text = [string]$Step.Title })
        }
    }
    # A run can fail outside its steps: before the first one starts, or while its results are saved.
    if ($Data.Status -eq 'failed' -and -not $AnyStepFailed -and $Data.Logs) {
        $Attention.Add(@{ action = 'Run the offboarding'; detail = [string]$Data.Logs })
    }

    $Blocks = [System.Collections.Generic.List[object]]::new()
    $Blocks.Add((New-CippReportPage -Title 'Offboarding Summary' -Subtitle $Username))
    $Intro = '<p>This report lists what was done when the account <b>{0}</b> was offboarded. The actions finished on {1}.</p>' -f [System.Net.WebUtility]::HtmlEncode($Username), [System.Net.WebUtility]::HtmlEncode($DateText)
    if ($Data.Reference) { $Intro += '<p>Reference: {0}</p>' -f [System.Net.WebUtility]::HtmlEncode([string]$Data.Reference) }
    $Blocks.Add((New-CippReportParagraph -Html $Intro))
    $Blocks.Add((New-CippReportStatRow -Stats @(
                @{ value = $Completed.Count; label = 'Completed' }
                if ($Scheduled.Count -gt 0) { @{ value = $Scheduled.Count; label = 'Scheduled' } }
                @{ value = $Attention.Count; label = 'Needs attention' }
            )))

    if ($Attention.Count -gt 0) {
        $Blocks.Add((New-CippReportTable -Title 'Needs attention' -Limit 0 -Columns @(@{ header = 'Action'; key = 'action'; width = 1.5; bold = $true }, @{ header = 'What happened'; key = 'detail'; width = 4 }) -Rows @($Attention)))
    } else {
        $Blocks.Add((New-CippReportClearBox -Title 'Nothing needs attention' -Content 'Every action finished without an error.'))
    }
    if ($Scheduled.Count -gt 0) {
        $Blocks.Add((New-CippReportBullets -Title 'Scheduled' -Items @($Scheduled)))
        $Blocks.Add((New-CippReportNote -Text 'These actions finish after the offboarding itself. Their outcome is not part of this report.'))
    }
    if ($Completed.Count -gt 0) {
        $Blocks.Add((New-CippReportBullets -Title 'Completed' -Items @($Completed)))
    }

    @{
        Blocks    = @($Blocks)
        Variables = @{
            coverlabel         = 'User Offboarding'
            coversubtitle      = "The actions taken to offboard $Username, and what still needs attention."
            covermeta          = "$Username`nCompleted $DateText"
            coverfooternote    = 'Confidential'
            coverfallbackimage = '/reportImages/working.jpg'
            footerlabel        = "$TenantName $([char]0x2014) User Offboarding $([char]0x2014) $Username"
        }
    }
}
