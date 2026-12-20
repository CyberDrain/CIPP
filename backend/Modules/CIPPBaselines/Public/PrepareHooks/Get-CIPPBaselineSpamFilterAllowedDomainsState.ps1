function Get-CIPPBaselineSpamFilterAllowedDomainsState {
    <#
    .SYNOPSIS
        Prepare hook for SpamFilterAllowedDomains: anti-spam policies with entries on an allow list.
    .DESCRIPTION
        Allowed sender addresses only count when the baseline opts in, which read.rows cannot
        express. Each list gets its own target set so the sweep clears only the list that has entries.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param($Item, $TenantFilter)

    $IncludeSenders = $Item.Variables.clearAllowedSenders -eq $true
    $Offending = [System.Collections.Generic.List[string]]::new()
    $DomainTargets = [System.Collections.Generic.List[object]]::new()
    $SenderTargets = [System.Collections.Generic.List[object]]::new()
    $Total = 0
    foreach ($Policy in @(New-CIPPDbRequest -TenantFilter $TenantFilter -Type 'ExoHostedContentFilterPolicy' -Fields 'Identity', 'AllowedSenders', 'AllowedSenderDomains')) {
        if (-not $Policy.Identity) { continue }
        $Total++
        $HasDomains = @($Policy.AllowedSenderDomains).Where({ $_ }, 'First').Count -gt 0
        $HasSenders = $IncludeSenders -and @($Policy.AllowedSenders).Where({ $_ }, 'First').Count -gt 0
        if ($HasDomains) { $DomainTargets.Add([PSCustomObject]@{ id = "$($Policy.Identity)" }) }
        if ($HasSenders) { $SenderTargets.Add([PSCustomObject]@{ id = "$($Policy.Identity)" }) }
        if ($HasDomains -or $HasSenders) { $Offending.Add("$($Policy.Identity)") }
    }
    if ($Total -eq 0) { return @{ Current = $null } }

    $Offending.Sort([System.StringComparer]::OrdinalIgnoreCase)
    @{
        Current = [PSCustomObject]@{
            offenders     = $Offending.ToArray()
            domainTargets = $DomainTargets.ToArray()
            senderTargets = $SenderTargets.ToArray()
        }
    }
}
