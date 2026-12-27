function Get-CippAccessReviewGap {
    <#
    .SYNOPSIS
    Internal helper for CIS 5.3.2 and 5.3.3: lists the CIS access review settings a definition does not meet.
    .DESCRIPTION
    Returns one short text per missed setting, or nothing when the definition meets all of them.
    Quarterly and longer reviews are stored as absoluteMonthly with an interval above 1, so the interval is graded too.
    #>
    [CmdletBinding()]
    [OutputType([string[]])]
    param(
        [Parameter(Mandatory)] $Definition,
        # 'Deny' for guest reviews (5.3.2), 'None' for privileged role reviews (5.3.3).
        [Parameter(Mandatory)] [string] $DefaultDecision
    )

    $Settings = $Definition.settings
    $Pattern = $Settings.recurrence.pattern
    $Range = $Settings.recurrence.range
    $Interval = $Pattern.interval -as [int]
    $IsFrequent = ($Pattern.type -eq 'weekly' -and $Interval -ge 1 -and $Interval -le 4) -or ($Pattern.type -eq 'absoluteMonthly' -and $Interval -eq 1)
    # The default decision only takes effect when defaultDecisionEnabled is on; off is 'No change'.
    $Decision = if ($Settings.defaultDecisionEnabled -eq $false) { 'None' } else { $Settings.defaultDecision }
    $Started = $Range.startDate -and ([datetime]$Range.startDate) -le (Get-Date)

    if (-not $IsFrequent) { 'recurrence is not monthly or more frequent' }
    if (-not $Started) { 'has not started yet' }
    if ($Range.type -ne 'noEnd') { 'has an end date' }
    if (@($Definition.reviewers).Where({ $_ }).Count -eq 0) { 'no reviewers' }
    if ($Settings.mailNotificationsEnabled -ne $true) { 'mail notifications off' }
    if ($Settings.reminderNotificationsEnabled -ne $true) { 'reminders off' }
    if ($Settings.justificationRequiredOnApproval -ne $true) { 'no reason required on approval' }
    if ($null -eq $Settings.instanceDurationInDays -or [int]$Settings.instanceDurationInDays -gt 14) { 'duration over 14 days' }
    if ($Settings.autoApplyDecisionsEnabled -ne $true) { 'results are not auto-applied' }
    if ($Decision -ne $DefaultDecision) { "decision when reviewers do not respond is '$Decision', not '$DefaultDecision'" }
}
