function Get-CIPPAuditLogRuleAnchor {
    <#
    .SYNOPSIS
        The cheap filter an audit log rule's Operation, UserId or UserKey condition gives the engine, or $null when the rule has none.
    .DESCRIPTION
        An anchor is an Operation condition using eq or in, or like with at least three characters of plain text; a rule
        without one is anchored the same way by a UserId condition, or else a UserKey one (both called UserId below). Every audit log rule needs one: it lets
        Get-CIPPAuditLogContent skip a blob without parsing it, and the engine run a record only through the rules its
        Operation, UserId or UserKey can satisfy. A rule without one would have to be tested on every record of every blob, so the
        engine skips it. When a rule has several such conditions the first Operation one that anchors is used; a record the
        rule matches satisfies all of them.

        Returns Field (Operation, UserId or UserKey), Literals (the eq/in values, compared without case), Patterns (the like values
        as WildcardPatterns) and Needles: text, one of which a blob holds whenever a record in it can satisfy the anchor. A
        value gives '"<Field>":"' followed by its plain leading characters, or, when it starts with a wildcard or other
        text, its longest plain run on its own. Plain means printable ASCII without a quote or backslash, which Microsoft's
        JSON writes as is. A value with no usable text means the condition cannot anchor the rule. A UserId like value must
        start with at least three characters of plain text (helpdesk@*): one that starts with a wildcard (*@contoso.com) could
        cover every account of a tenant, and so every record.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param($Conditions)

    $Plain = [regex]'[\x20\x21\x23-\x5B\x5D-\x7E]+'
    foreach ($Field in 'Operation', 'UserId', 'UserKey') {
        foreach ($Condition in @($Conditions)) {
            if ([string]$Condition.Property.label -ne $Field) { continue }
            $Operator = ([string]$Condition.Operator.value).ToLowerInvariant()
            if ($Operator -notin @('eq', 'in', 'like')) { continue }
            $Literals = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::InvariantCultureIgnoreCase)
            $Patterns = [System.Collections.Generic.List[System.Management.Automation.WildcardPattern]]::new()
            $Needles = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
            $Anchored = $true
            $Values = @(foreach ($Value in @($Condition.Input.value)) { if (-not [string]::IsNullOrEmpty([string]$Value)) { [string]$Value } })
            if ($Values.Count -eq 0) { continue }
            foreach ($Value in $Values) {
                # The text a matching value must start with, and the plain runs it must contain anywhere.
                $Lead = if ($Operator -eq 'like') { ($Value -split '[*?\[]', 2)[0] } else { $Value }
                $LeadMatch = $Plain.Match($Lead)
                $Needle = if ($LeadMatch.Success -and $LeadMatch.Index -eq 0 -and ($LeadMatch.Length -ge 3 -or $LeadMatch.Length -eq $Value.Length)) {
                    '"' + $Field + '":"' + $LeadMatch.Value
                } elseif ($Field -eq 'Operation') {
                    $Longest = ''
                    foreach ($Run in ($Value -split '[*?\[\]]')) {
                        foreach ($Part in $Plain.Matches($Run)) { if ($Part.Length -gt $Longest.Length) { $Longest = $Part.Value } }
                    }
                    if ($Longest.Length -ge 3) { $Longest }
                }
                if (-not $Needle) { $Anchored = $false; break }
                [void]$Needles.Add($Needle)
                if ($Operator -eq 'like') { $Patterns.Add([System.Management.Automation.WildcardPattern]::new($Value, [System.Management.Automation.WildcardOptions]::IgnoreCase)) }
                else { [void]$Literals.Add($Value) }
            }
            if ($Anchored) {
                return [pscustomobject]@{ Field = $Field; Literals = $Literals; Patterns = $Patterns.ToArray(); Needles = @($Needles) }
            }
        }
    }
    $null
}
