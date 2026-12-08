function Invoke-CIPPBaselineEnableLitigationHold {
    <#
    .SYNOPSIS
        Executor for EnableLitigationHold: rereads the targets' live holds in one mailbox scan, then writes only to
        mailboxes still off or shorter than the days set.
    .DESCRIPTION
        The prepare hook grades the Mailboxes cache, which can be a day old. Just before writing, one paged
        Get-Mailbox scan reads every hold as it is now; targets are matched on ExchangeGuid and their UPN. A hold
        that is now on (no days set), equal, longer or Unlimited is left alone. A target whose live hold cannot be
        read, a write that fails and a write Exchange never answers all count as failed: some failed logs a
        warning, all failed throws. A failed scan page throws before any write.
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
    $Failures = [System.Collections.Generic.List[string]]::new()
    $LeftAlone = [System.Collections.Generic.List[string]]::new()
    $Confirmed = foreach ($Target in $Targets) {
        $Row = if ($Target.guid) { $Live["$($Target.guid)"] }
        $HoldEnabled = $Row.LitigationHoldEnabled
        $Duration = [string]$Row.LitigationHoldDuration
        $ReadDuration = $GradeDuration -and $HoldEnabled -eq $true -and $Duration -ne 'Unlimited'
        if (-not $Row -or -not [string]::Equals($Row.UserPrincipalName, $Target.id, [StringComparison]::OrdinalIgnoreCase) -or
            ($HoldEnabled -ne $false -and $HoldEnabled -ne $true) -or
            ($ReadDuration -and -not [timespan]::TryParse($Duration, $Culture, [ref]$Held))) {
            $Failures.Add("$($Target.id) -> live hold could not be read")
        } elseif ($HoldEnabled -eq $false -or ($ReadDuration -and ($Unlimited -or $Held.TotalDays -lt $Days))) {
            $Target
        } else {
            $LeftAlone.Add("$($Target.id) ($Duration)")
        }
    }
    $Unread = $Failures.Count
    $Attempted = $Unread + @($Confirmed).Count

    if ($LeftAlone.Count -gt 0) {
        Write-LogMessage -API 'Baselines' -tenant $TenantFilter -message "EnableLitigationHold: $($LeftAlone.Count) of $($Targets.Count) mailboxes left alone, their live hold is already on and not shorter than the days set. $($LeftAlone.GetRange(0, [Math]::Min(10, $LeftAlone.Count)) -join ' | ')" -Sev 'Info'
    }
    if ($Attempted -eq 0) { return [PSCustomObject]@{ Changed = $false } }

    if ($null -ne $Confirmed) {
        $Write = @($Remediate.writes)[0]
        $Parameters = @{}
        foreach ($Property in $Write.params.PSObject.Properties) { if ($Property.Name -ne 'Identity') { $Parameters[$Property.Name] = $Property.Value } }
        $Requests = foreach ($Target in $Confirmed) {
            $TargetParameters = $Parameters.Clone()
            $TargetParameters['Identity'] = $Target.id
            @{ CmdletInput = @{ CmdletName = "$($Write.cmdlet)"; Parameters = $TargetParameters }; OperationGuid = $Target.id }
        }
        $Replies = @{}
        foreach ($Result in @(New-ExoBulkRequest -tenantid $TenantFilter -cmdletArray @($Requests) -useSystemMailbox $true -MaxConcurrency 16)) {
            if ($Result.OperationGuid) { $Replies["$($Result.OperationGuid)"] = $Result }
        }
        foreach ($Target in $Confirmed) {
            $Reply = $Replies[$Target.id]
            if (-not $Reply) { $Failures.Add("$($Target.id) -> no reply from Exchange") }
            elseif ($Reply.error) { $Failures.Add("$($Target.id) -> $($Reply.error)") }
        }
    }

    if ($Failures.Count -gt 0) {
        Write-LogMessage -API 'Baselines' -tenant $TenantFilter -message "EnableLitigationHold: $($Failures.Count) of $Attempted mailboxes not changed. $($Failures.GetRange(0, [Math]::Min(10, $Failures.Count)) -join ' | ')" -Sev 'Warning'
    }
    if ($Failures.Count -ge $Attempted) {
        throw "EnableLitigationHold: none of $Attempted mailboxes changed. $($Failures[0])"
    }

    try {
        $null = Set-CIPPDBCacheMailboxes -TenantFilter $TenantFilter -Types 'None'
    } catch {
        Write-Information "Baselines: cache refresh for Mailboxes on $TenantFilter after EnableLitigationHold failed: $($_.Exception.Message)"
    }
}
