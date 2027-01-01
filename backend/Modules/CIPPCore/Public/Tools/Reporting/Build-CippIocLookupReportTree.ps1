function Build-CippIocLookupReportTree {
    <#
    .SYNOPSIS
        Compose the IOC lookup report for one tenant as a component tree.
    .DESCRIPTION
        Pure composition from one tenant's stored result of an IOC lookup. Written for an executive reader:
        what was checked, what was found and what to do. Returns @{ Blocks; Variables } for ConvertTo-CippReportPdf.
    .PARAMETER Data
        TenantName, DateFormat, Lookup (Name, LookedFor, StartDate, EndDate), State (Level, AccountsReached,
        AccountsTried, AppsInstalled, Checks[]) and Events[].
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][hashtable]$Data)

    $TenantName = [string]$Data.TenantName
    $Encoded = [System.Net.WebUtility]::HtmlEncode($TenantName)
    $Lookup = $Data.Lookup
    $State = $Data.State
    $Events = @($Data.Events ?? @())
    $DateFormat = [string]$Data.DateFormat
    $From = Format-CippReportDate -Date (ConvertTo-CippReportTime -Value $Lookup.StartDate) -DateFormat $DateFormat
    $To = Format-CippReportDate -Date (ConvertTo-CippReportTime -Value $Lookup.EndDate) -DateFormat $DateFormat
    $Level = [string]$State.Level
    $CheckNames = [ordered]@{
        SignIns      = 'Sign-ins to your accounts, including those made in the background and by apps'
        AuditLog     = 'Activity in Microsoft 365 from the reported addresses'
        AppInstalled = 'Whether a reported app is present in your environment, and what it is allowed to do'
        AppCredentials = 'Secrets or certificates added to a reported app'
        AppChanges   = 'Changes made to a reported app, such as new access or new credentials'
        AppActivity  = 'Changes a reported app made in your environment'
        Accounts     = 'Accounts, including deleted ones, with a name from the notice'
        AccountActivity = 'Changes made to or by those accounts'
    }

    $Blocks = [System.Collections.Generic.List[object]]::new()
    $Blocks.Add((New-CippReportPage -Title 'Summary' -Subtitle 'What we checked and what we found'))
    $Blocks.Add((New-CippReportParagraph -Html ('<p>Following <b>{0}</b>, we checked the Microsoft 365 environment of <b>{1}</b> for any activity from the addresses, programs, apps and accounts named in that notice. We looked for {2}, from {3} to {4}.</p>' -f [System.Net.WebUtility]::HtmlEncode([string]$Lookup.Name), $Encoded, [System.Net.WebUtility]::HtmlEncode([string]$Lookup.LookedFor), $From, $To)))

    switch ($Level) {
        'Activity found' { $Blocks.Add((New-CippReportAlertBox -Title 'We found activity in your environment' -Content 'One or more of your accounts were signed in to or used from a reported address, an account with a reported name is present, or a reported app made changes. The details are on the next page. We recommend acting on this today.')) }
        'App installed' { $Blocks.Add((New-CippReportInfoBox -Tone warn -Title 'A reported app is present, with no sign of misuse' -Content 'An app named in the notice is installed in your environment. We found no sign-in and no change by it in the period we checked. We recommend reviewing whether it is still needed.')) }
        'Attempts only' { $Blocks.Add((New-CippReportInfoBox -Tone ok -Title 'Sign-ins were attempted, and none succeeded' -Content 'Someone tried to sign in to your accounts from a reported address. Every attempt was stopped. No account was accessed.')) }
        default { $Blocks.Add((New-CippReportClearBox -Title 'We found no activity in your environment' -Content 'None of the reported addresses, programs or apps appear in your sign-ins or activity for the period we checked.')) }
    }

    $Blocks.Add((New-CippReportStatRow -Stats @(
                @{ value = [int]$State.AccountsReached; label = 'Accounts with activity' }
                @{ value = [int]$State.AccountsTried; label = 'Accounts with blocked attempts' }
                @{ value = [int]$State.AppsInstalled; label = 'Reported apps present' }
                @{ value = $Events.Count; label = 'Events recorded' }
            )))

    $Actions = switch ($Level) {
        'Activity found' {
            @{ label = 'Secure the accounts involved.'; text = 'Reset their passwords and sign them out everywhere, so any access the attacker still holds ends.' }
            @{ label = 'Review what was done.'; text = 'Go through the events on the next page with your IT provider and undo anything that was not done by your own people.' }
            @{ label = 'Review the reported apps.'; text = 'Remove any reported app that is not needed, and replace the credentials of any that stays.' }
            @{ label = 'Consider your obligations.'; text = 'Depending on what was accessed, you may need to inform customers, your insurer or a regulator. Your IT provider can help establish what was reached.' }
        }
        'App installed' {
            @{ label = 'Decide whether the app is still needed.'; text = 'If it is not, have it removed. If it is, ask the vendor to confirm it is safe to keep using.' }
            @{ label = 'Replace its credentials.'; text = 'New credentials make sure nobody else can act as the app.' }
        }
        'Attempts only' {
            @{ label = 'No action is needed now.'; text = 'Your sign-in protection worked as intended.' }
            @{ label = 'Keep sign-in protection in place.'; text = 'Multi-factor authentication for every account is what stops attempts like these.' }
        }
        default {
            @{ label = 'No action is needed.'; text = 'We will repeat this check if the notice is updated with new information.' }
        }
    }
    $Blocks.Add((New-CippReportBullets -Title 'What we recommend' -Items @($Actions)))

    if ($Events.Count -gt 0) {
        $Shown = [math]::Min($Events.Count, 60)
        $Blocks.Add((New-CippReportPage -Title 'What Happened' -Subtitle 'The sign-ins, activity and changes we found'))
        $Blocks.Add((New-CippReportParagraph -Text $(if ($Events.Count -gt $Shown) { "The $Shown most recent of $($Events.Count) events are listed, newest first. Your IT provider holds the complete list." } else { 'Every event we found is listed, newest first.' })))
        $Blocks.Add((New-CippReportTable -Limit $Shown -Columns @(@{ header = 'When'; key = 'when'; width = 1.6 }, @{ header = 'What happened'; key = 'what'; width = 2.6; bold = $true }, @{ header = 'Account or app'; key = 'who'; width = 2.4 }, @{ header = 'From'; key = 'from'; width = 1.6 }, @{ header = 'Outcome'; key = 'outcome'; width = 1.2 }) -Rows @(
                    foreach ($Entry in $Events[0..($Shown - 1)]) {
                        @{
                            when    = if ($Entry.Time) { Format-CippReportDate -Date (ConvertTo-CippReportTime -Value $Entry.Time) -Style DateTime -DateFormat $DateFormat } else { '' }
                            what    = if ($Entry.Detail) { "$($Entry.Operation). $($Entry.Detail)" } else { [string]$Entry.Operation }
                            who     = [string]$Entry.Account
                            from    = (@($Entry.Address, $Entry.Country).Where({ $_ }) -join ', ')
                            outcome = [string]$Entry.Result
                        }
                    }
                )))
    }

    $Blocks.Add((New-CippReportPage -Title 'How We Checked' -Subtitle 'What this check covers, and what it does not'))
    $Blocks.Add((New-CippReportTable -Limit 10 -EmptyText 'The check did not complete for this environment.' -Columns @(@{ header = 'What we checked'; key = 'check'; width = 4 }, @{ header = 'Result'; key = 'result'; width = 2 }) -Rows @(
                foreach ($Check in @($State.Checks)) {
                    if (-not $CheckNames.Contains([string]$Check.Check)) { continue }
                    @{ check = $CheckNames[[string]$Check.Check]; result = switch ([string]$Check.Status) { 'Done' { 'Completed' } 'Unavailable' { 'Not available for this environment' } default { 'Partly completed' } } }
                }
            )))
    $Blocks.Add((New-CippReportBullets -Title 'Scope' -Items @(
                @{ label = 'Microsoft 365 only.'; text = 'The check covers sign-ins, activity and apps in Microsoft 365. It does not cover other systems, devices or networks.' }
                @{ label = 'The period shown.'; text = "The check covers $From to $To. Activity before that period is not included." }
                @{ label = 'The published indicators.'; text = 'The check looks for what the notice names. If the notice is updated, the check should be repeated.' }
                @{ label = 'No content was read.'; text = 'We looked at who signed in and what was done, not at the contents of email or files.' }
            )))

    @{
        Blocks    = @($Blocks)
        Variables = @{
            coverlabel         = 'Security Advisory Check'
            coversubtitle      = "What we checked for $TenantName following $($Lookup.Name), and what we found."
            covermeta          = "Period checked: $From to $To"
            coverfooternote    = "Confidential $([char]0x2014) For the management of $TenantName"
            coverfallbackimage = '/reportImages/glasses.jpg'
            footerlabel        = "$TenantName $([char]0x2014) Security Advisory Check $([char]0x2014) $($Lookup.Name)"
        }
    }
}
