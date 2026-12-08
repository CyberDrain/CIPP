function Invoke-CIPPBaselineEnableLitigationHold {
    <#
    .SYNOPSIS
        Executor for EnableLitigationHold: rereads the targets' live holds in one mailbox scan, then hands the mailboxes
        still off or shorter than the days set to ExoBulkSweep.
    .DESCRIPTION
        The hook grades the Mailboxes cache, which can be a day old, so the holds are read again just before writing.
        Targets are matched on ExchangeGuid and UPN; one that cannot be read is not written. The mailboxes about to
        change are logged with their hold before the change, so a run can be undone.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param($Remediate, $TenantFilter, $Current)

    if (-not ($Current -and $Current.PSObject.Properties.Name -contains 'targets')) {
        throw 'EnableLitigationHold: the prepare hook produced no targets to remediate.'
    }
    $Targets = @(@($Current.targets).Where({ $_.id }))
    if ($Targets.Count -eq 0) { return [PSCustomObject]@{ Changed = $false } }

    $Unlimited = "$($Current.days)" -eq 'Unlimited'
    $Days = [int]($Current.days -as [int])
    $GradeDuration = $Unlimited -or $Days -gt 0

    $Live = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($Target in $Targets) { if ($Target.guid) { $Live["$($Target.guid)"] = $null } }
    New-ExoRequest -tenantid $TenantFilter -cmdlet 'Get-Mailbox' -cmdParams @{ ResultSize = 'Unlimited' } -Select 'ExchangeGuid,UserPrincipalName,LitigationHoldEnabled,LitigationHoldDuration' -StreamPages | & {
        process {
            foreach ($Mailbox in $_.Value) {
                if ($Live.ContainsKey("$($Mailbox.ExchangeGuid)")) { $Live["$($Mailbox.ExchangeGuid)"] = $Mailbox }
            }
        }
    }

    $Held = [timespan]::Zero
    $Culture = [cultureinfo]::InvariantCulture
    $Unread = [System.Collections.Generic.List[string]]::new()
    $LeftAlone = [System.Collections.Generic.List[string]]::new()
    $Changing = [System.Collections.Generic.List[string]]::new()
    $Confirmed = foreach ($Target in $Targets) {
        $Row = if ($Target.guid) { $Live["$($Target.guid)"] }
        $HoldEnabled = $Row.LitigationHoldEnabled
        $Duration = [string]$Row.LitigationHoldDuration
        $ReadDuration = $GradeDuration -and $HoldEnabled -eq $true -and $Duration -ne 'Unlimited'
        if (-not $Row -or -not [string]::Equals($Row.UserPrincipalName, $Target.id, [StringComparison]::OrdinalIgnoreCase) -or
            ($HoldEnabled -ne $false -and $HoldEnabled -ne $true) -or
            ($ReadDuration -and -not [timespan]::TryParse($Duration, $Culture, [ref]$Held))) {
            $Unread.Add($Target.id)
        } elseif ($HoldEnabled -eq $false -or ($ReadDuration -and ($Unlimited -or $Held.TotalDays -lt $Days))) {
            $Changing.Add("$($Target.id) ($($HoldEnabled ? $Duration : 'no hold'))")
            $Target
        } else {
            $LeftAlone.Add("$($Target.id) ($Duration)")
        }
    }

    if ($LeftAlone.Count -gt 0) {
        Write-LogMessage -API 'Baselines' -tenant $TenantFilter -message "EnableLitigationHold: $($LeftAlone.Count) mailboxes left alone, their live hold is already on and not shorter than the days set: $($LeftAlone.GetRange(0, [Math]::Min(100, $LeftAlone.Count)) -join ', ')" -Sev 'Info'
    }
    if ($Unread.Count -gt 0) {
        Write-LogMessage -API 'Baselines' -tenant $TenantFilter -message "EnableLitigationHold: $($Unread.Count) mailboxes not changed, their live hold could not be read; the next run checks them again: $($Unread.GetRange(0, [Math]::Min(100, $Unread.Count)) -join ', ')" -Sev 'Warning'
    }
    if ($null -eq $Confirmed) {
        if ($Unread.Count -gt 0) { throw "EnableLitigationHold: nothing written, the live hold could not be read for $($Unread.Count) of $($Targets.Count) target mailboxes." }
        return [PSCustomObject]@{ Changed = $false }
    }

    Write-LogMessage -API 'Baselines' -tenant $TenantFilter -message "EnableLitigationHold: changing $($Changing.Count) mailboxes, hold before the change: $($Changing.GetRange(0, [Math]::Min(100, $Changing.Count)) -join ', ')$($Changing.Count -gt 100 ? " and $($Changing.Count - 100) more (all in this entry's log data)" : '')" -Sev 'Info' -LogData @($Changing)

    Invoke-CIPPBaselineExoBulkSweep -Remediate $Remediate -TenantFilter $TenantFilter -Current ([PSCustomObject]@{ targets = @($Confirmed) })
}
