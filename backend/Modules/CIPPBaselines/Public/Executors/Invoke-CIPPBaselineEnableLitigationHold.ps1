function Invoke-CIPPBaselineEnableLitigationHold {
    <#
    .SYNOPSIS
        Executor for EnableLitigationHold: rereads each target's live hold, then hands the writes to ExoBulkSweep.
    .DESCRIPTION
        The prepare hook grades the Mailboxes cache, which can be a day old. A hold switched on or lengthened since
        then must never be overwritten, so the targets' live holds are read in one batch and only mailboxes that
        still need the write are swept: hold off, or (with days set) a live duration that is shorter than the days.
        A mailbox whose live hold cannot be read is not written. If none can be read, nothing is written and it throws.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param($Remediate, $TenantFilter, $Current)

    if (-not ($Current -and $Current.PSObject.Properties.Name -contains 'targets')) {
        throw 'EnableLitigationHold: the prepare hook produced no targets to remediate.'
    }
    $Targets = @(@($Current.targets).Where({ $_.id }))
    if ($Targets.Count -eq 0) { return }

    $Unlimited = "$($Current.days)" -eq 'Unlimited'
    $Days = [int]($Current.days -as [int])
    $GradeDuration = $Unlimited -or $Days -gt 0

    $Reads = foreach ($Target in $Targets) {
        @{ CmdletInput = @{ CmdletName = 'Get-Mailbox'; Parameters = @{ Identity = $Target.id } }; OperationGuid = $Target.id }
    }
    $Live = @{}
    foreach ($Row in @(New-ExoBulkRequest -tenantid $TenantFilter -cmdletArray @($Reads) -Select 'UserPrincipalName,LitigationHoldEnabled,LitigationHoldDuration' -useSystemMailbox $true -MaxConcurrency 16)) {
        if ($Row.OperationGuid) { $Live["$($Row.OperationGuid)"] = $Row }
    }

    $Held = [timespan]::Zero
    $Unread = 0
    $Skipped = [System.Collections.Generic.List[string]]::new()
    $Confirmed = foreach ($Target in $Targets) {
        $Row = $Live[$Target.id]
        if (-not $Row -or $Row.error -or $null -eq $Row.LitigationHoldEnabled) {
            $Unread++
            $Skipped.Add("$($Target.id) -> live hold not read$($Row.error ? ": $($Row.error)" : '')")
        } elseif ($Row.LitigationHoldEnabled -eq $false -or ($GradeDuration -and $Row.LitigationHoldEnabled -eq $true -and
                [timespan]::TryParse("$($Row.LitigationHoldDuration)", [cultureinfo]::InvariantCulture, [ref]$Held) -and ($Unlimited -or $Held.TotalDays -lt $Days))) {
            $Target
        } else {
            $Skipped.Add("$($Target.id) -> live hold already on, duration $($Row.LitigationHoldDuration)")
        }
    }

    if ($Skipped.Count -gt 0) {
        Write-LogMessage -API 'Baselines' -tenant $TenantFilter -message "EnableLitigationHold: $($Skipped.Count) of $($Targets.Count) mailboxes not written. $($Skipped.GetRange(0, [Math]::Min(10, $Skipped.Count)) -join ' | ')" -Sev ($Unread -gt 0 ? 'Warning' : 'Info')
    }
    if ($null -eq $Confirmed) {
        if ($Unread -gt 0) { throw "EnableLitigationHold: nothing written, the live hold of $Unread of $($Targets.Count) mailboxes could not be read. $($Skipped[0])" }
        return [PSCustomObject]@{ Changed = $false }
    }

    Invoke-CIPPBaselineExoBulkSweep -Remediate $Remediate -TenantFilter $TenantFilter -Current ([PSCustomObject]@{ targets = @($Confirmed) })
}
