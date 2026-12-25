function Get-CIPPBaselineDisablePOPIMAPState {
    <#
    .SYNOPSIS
        Prepare hook for DisablePOPIMAP: CAS mailbox plans and mailboxes that still allow POP or IMAP.
    .DESCRIPTION
        Joins two caches (plans for new mailboxes, CAS mailboxes for existing ones) and drops the
        operator's excluded mailboxes, which a declarative read.rows cannot do.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        $Item,
        $TenantFilter
    )

    $Plans = @(@(New-CIPPDbRequest -TenantFilter $TenantFilter -Type 'ExoCASMailboxPlans').Where({ $_ }))
    if ($Plans.Count -eq 0) { return @{ Current = $null } }
    $Mailboxes = @(Get-CIPPBaselineCacheRows -TenantFilter $TenantFilter -Type 'CASMailbox' -CollectorType 'CASMailboxes' -Fields 'Guid', 'PrimarySmtpAddress', 'PopEnabled', 'ImapEnabled')
    if ($Mailboxes.Count -eq 0) { return @{ Current = $null; NoDataReason = 'the CAS mailbox cache could not be collected' } }

    $Excluded = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($Entry in @($Item.Variables.excludedMailboxes)) {
        $Value = "$($Entry.value ?? $Entry)".Trim()
        if ($Value) { $null = $Excluded.Add($Value) }
    }

    $PlanNames = [System.Collections.Generic.List[string]]::new()
    $PlanTargets = [System.Collections.Generic.List[object]]::new()
    foreach ($Plan in $Plans) {
        if ($Plan.PopEnabled -eq $false -and $Plan.ImapEnabled -eq $false) { continue }
        $PlanNames.Add("$($Plan.Name)")
        $PlanTargets.Add([PSCustomObject]@{ id = "$($Plan.Identity ?? $Plan.Name)" })
    }

    $MailboxNames = [System.Collections.Generic.List[string]]::new()
    $MailboxTargets = [System.Collections.Generic.List[object]]::new()
    foreach ($Mailbox in $Mailboxes) {
        if ($Mailbox.PopEnabled -eq $false -and $Mailbox.ImapEnabled -eq $false) { continue }
        if ($Excluded.Contains("$($Mailbox.PrimarySmtpAddress)")) { continue }
        $MailboxNames.Add("$($Mailbox.PrimarySmtpAddress)")
        $MailboxTargets.Add([PSCustomObject]@{ id = "$($Mailbox.Guid)" })
    }
    $PlanNames.Sort([StringComparer]::OrdinalIgnoreCase)
    $MailboxNames.Sort([StringComparer]::OrdinalIgnoreCase)

    @{
        Current = [PSCustomObject]@{
            mailboxPlans   = $PlanNames.ToArray()
            mailboxes      = $MailboxNames.ToArray()
            planTargets    = $PlanTargets.ToArray()
            mailboxTargets = $MailboxTargets.ToArray()
        }
    }
}
