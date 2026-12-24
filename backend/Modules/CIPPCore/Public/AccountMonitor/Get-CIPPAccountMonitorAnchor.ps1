function Get-CIPPAccountMonitorAnchor {
    <#
    .SYNOPSIS
        The operations Account Monitoring reads, in the shape of an audit log rule's anchor.
    .DESCRIPTION
        Config/AccountMonitorRules.json lists the operations its rules look at (sign-ins, mailbox and inbox rule changes,
        consent, app credentials, role changes, sign-in methods) and Get-CIPPBecHeuristics the mail flow rule operations. The
        feed's prefilter treats them as one more rule: a blob without any of the needles is not read, and a record is built
        only when its Operation is one of these or one an alert rule anchors on. Returns Literals, Patterns and Needles as
        Get-CIPPAuditLogRuleAnchor does.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param()

    $Now = [datetime]::UtcNow
    if ($null -ne $script:AccountMonitorAnchor -and $script:AccountMonitorAnchor.Expires -gt $Now) { return $script:AccountMonitorAnchor.Anchor }
    $Rules = Get-CIPPAccountMonitorRules
    $Heuristics = Get-CIPPBecHeuristics
    $Literals = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::InvariantCultureIgnoreCase)
    $Patterns = [System.Collections.Generic.List[System.Management.Automation.WildcardPattern]]::new()
    $Needles = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($Operation in @($Rules.operations.literals) + @($Heuristics.transportRules.operations).Where({ $_ -notmatch '^(Remove|Disable)-' })) {
        if (-not $Operation) { continue }
        # Directory operations are logged with a full stop ('Add member to role.'); the rules read both.
        if ($Literals.Add([string]$Operation)) { [void]$Needles.Add('"Operation":"' + $Operation) }
        [void]$Literals.Add("$Operation.")
    }
    foreach ($Like in @($Rules.operations.like)) {
        $Patterns.Add([System.Management.Automation.WildcardPattern]::new([string]$Like, [System.Management.Automation.WildcardOptions]::IgnoreCase))
        $Longest = ''
        foreach ($Run in ([string]$Like -split '[*?\[\]]')) { if ($Run.Length -gt $Longest.Length) { $Longest = $Run } }
        [void]$Needles.Add($Longest)
    }
    $Anchor = [pscustomobject]@{ Literals = $Literals; Patterns = $Patterns.ToArray(); Needles = @($Needles) }
    # Read again after ten minutes: the mail flow rule operations come from the heuristics, which an update can change.
    $script:AccountMonitorAnchor = @{ Expires = $Now.AddMinutes(10); Anchor = $Anchor }
    $Anchor
}
