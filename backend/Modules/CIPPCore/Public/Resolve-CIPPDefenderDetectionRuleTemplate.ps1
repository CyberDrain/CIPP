function Resolve-CIPPDefenderDetectionRuleTemplate {
    <#
    .SYNOPSIS
        Checks a custom detection template and returns it in its stored shape
    .DESCRIPTION
        Used by the template endpoints and by the baseline hook, because a template imported from a repository skips
        the form, and because Microsoft accepts much that cannot work. Returns the template. Throws an
        ArgumentException with one sentence on the first thing wrong. A template raises alerts only: it holds no
        response actions and no device scope.
    .PARAMETER Template
        The template to check, as an object with displayName, alertTitle, alertDescription, severity, frequency,
        queryText, recommendedActions, tactics, entityMappings and customDetails
    .PARAMETER Others
        The other saved templates, whose names and alert titles may not be used again
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param($Template, [object[]]$Others)

    foreach ($Field in @(
            @{ Name = 'displayName'; Label = 'a name' }
            @{ Name = 'alertTitle'; Label = 'an alert title' }
            @{ Name = 'alertDescription'; Label = 'an alert description' }
            @{ Name = 'queryText'; Label = 'a query' }
        )) {
        $Value = $Template.($Field.Name)
        if ($Value -isnot [string] -or [string]::IsNullOrWhiteSpace($Value)) { throw [System.ArgumentException]::new("The template needs $($Field.Label).") }
    }
    $DisplayName = $Template.displayName.Trim()
    $AlertTitle = $Template.alertTitle.Trim()
    $Query = $Template.queryText
    # Strings are matched first, so a // or ; inside one is not read as a comment or the end of a statement.
    $Literals = @'
(?s)```.*?```|@"(?:""|[^"])*"|@'(?:''|[^'])*'|"(?:\\.|[^"\\\n])*"|'(?:\\.|[^'\\\n])*'|(//[^\n]*)
'@
    $Last = @([regex]::Replace($Query, $Literals, ' ').Split(';').Where({ -not [string]::IsNullOrWhiteSpace($_) }))[-1]
    # arg_max(Timestamp, *) and take_any(*) keep every column.
    $Last = $Last -creplace '\bsummarize\b[^|]*?\b(arg_max|arg_min|take_any)\s*\((?:[^()]*,)?\s*\*\s*\)', ' '
    while ($Last -match '\([^()]*\)') { $Last = $Last -replace '\([^()]*\)', ' ' }
    # Without one of these a query returns every column, so it need not name any.
    $Picks = $Last -cmatch '\|\s*(project|project-keep|summarize|distinct|make-series|count|top-nested|top-hitters|sample-distinct|reduce)(?![-\w])'
    if ($Picks -and (-not $Query.Contains('Timestamp', [System.StringComparison]::Ordinal) -or -not $Query.Contains('ReportId', [System.StringComparison]::Ordinal))) {
        throw [System.ArgumentException]::new('The query picks its columns, so it must return Timestamp and ReportId from the same event. Name both in it.')
    }
    $Frequency = "$($Template.frequency)"
    if ($Frequency -cnotin 'PT0S', 'PT1H', 'PT3H', 'PT12H', 'P1D') {
        throw [System.ArgumentException]::new("The frequency '$Frequency' is not one of: PT0S (near real time), PT1H, PT3H, PT12H or P1D (every 24 hours).")
    }
    $Severity = "$($Template.severity)".ToLowerInvariant()
    if ($Severity -cnotin 'informational', 'low', 'medium', 'high') {
        throw [System.ArgumentException]::new('The severity must be informational, low, medium or high.')
    }
    if ($null -ne $Template.recommendedActions -and $Template.recommendedActions -isnot [string]) {
        throw [System.ArgumentException]::new('The recommended actions must be text.')
    }
    $Acts = $false
    foreach ($Action in $Template.automatedActions.PSObject.Properties) { if ($Action.Value) { $Acts = $true } }
    if ($Acts -or $Template.organizationalScope -or $Template.automatedActionNames -or $Template.deviceGroups) {
        throw [System.ArgumentException]::new('A template raises alerts only: remove the response actions and the device scope.')
    }

    $Parts = ConvertTo-CIPPDefenderAlertContent -Tactics $Template.tactics -EntityMappings $Template.entityMappings -CustomDetails $Template.customDetails
    if ($Parts.tactics.Count -eq 0) { throw [System.ArgumentException]::new('Pick at least one MITRE ATT&CK tactic.') }
    $KnownTactics = 'Reconnaissance', 'ResourceDevelopment', 'InitialAccess', 'Execution', 'Persistence', 'PrivilegeEscalation', 'DefenseEvasion', 'CredentialAccess', 'Discovery', 'LateralMovement', 'Collection', 'CommandAndControl', 'Exfiltration', 'Impact', 'Malware', 'Ransomware', 'SuspiciousActivity', 'UnwantedSoftware'
    $SeenTactics = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    foreach ($Tactic in $Parts.tactics) {
        if ($Tactic.tactic -cnotin $KnownTactics) {
            throw [System.ArgumentException]::new("'$($Tactic.tactic)' is not a tactic Microsoft accepts. Use its exact spelling, for example InitialAccess.")
        }
        if (-not $SeenTactics.Add($Tactic.tactic)) { throw [System.ArgumentException]::new("The tactic $($Tactic.tactic) is listed twice. List its techniques together.") }
        foreach ($Technique in $Tactic.techniques) {
            if ($Technique.technique -cnotmatch '\AT\d{4}\z') {
                throw [System.ArgumentException]::new("'$($Technique.technique)' is not a technique ID. Use the form T1098, and T1098.005 for a sub-technique.")
            }
            foreach ($Sub in $Technique.subTechniques) {
                if ($Sub -cnotmatch "\A$($Technique.technique)\.\d{3}\z") { throw [System.ArgumentException]::new("'$Sub' is not a sub-technique of $($Technique.technique).") }
            }
        }
    }

    $KnownTypes = 'accounts', 'amazonResources', 'azureResources', 'cloudApplications', 'dns', 'files', 'googleCloudResources', 'hosts', 'ips', 'mailboxes', 'mailClusters', 'mailMessages', 'oAuthApplications', 'processes', 'registryValues', 'securityGroups', 'urls'
    $Columns = [System.Collections.Generic.List[string]]::new()
    foreach ($Type in $Parts.entityMappings.PSObject.Properties) {
        if ($Type.Name -cnotin $KnownTypes) { throw [System.ArgumentException]::new("'$($Type.Name)' is not an entity type Microsoft accepts.") }
        foreach ($Entry in $Type.Value) {
            foreach ($Identifier in $Entry.PSObject.Properties) { $Columns.Add($Identifier.Value) }
        }
    }
    if ($Columns.Count -eq 0) { throw [System.ArgumentException]::new('Map at least one entity, for example an account or a device, to the query column that holds it.') }
    $Named = -not $Picks
    foreach ($Column in $Columns) { if ($Query.Contains($Column, [System.StringComparison]::Ordinal)) { $Named = $true; break } }
    if (-not $Named) { throw [System.ArgumentException]::new("None of the mapped columns ($($Columns -join ', ')) appears in the query. Map an entity to a column the query returns.") }

    $Placeholders = [regex]::Matches("$AlertTitle`n$($Template.alertDescription)", '\{\{[^{}]+\}\}').Count
    if ($Placeholders -gt 3) { throw [System.ArgumentException]::new("The alert title and description hold $Placeholders {{column}} placeholders. Microsoft allows 3 in total.") }

    if ($Frequency -ceq 'PT0S') {
        foreach ($Token in [regex]::Matches($Query, $Literals)) {
            if ($Token.Groups[1].Success) { throw [System.ArgumentException]::new('A near real time rule cannot hold comments. Remove the // comments from the query.') }
        }
    }

    foreach ($Other in $Others) {
        if ([string]::Equals("$($Other.displayName)".TrimEnd(), $DisplayName, [System.StringComparison]::OrdinalIgnoreCase)) {
            throw [System.ArgumentException]::new("Another template already uses the name '$DisplayName'. A tenant holds only one rule of each name.")
        }
        if ([string]::Equals("$($Other.alertTitle)".TrimEnd(), $AlertTitle, [System.StringComparison]::OrdinalIgnoreCase)) {
            throw [System.ArgumentException]::new("The template '$($Other.displayName)' already uses the alert title '$AlertTitle'. A tenant holds only one rule of each alert title.")
        }
    }

    $Clean = [ordered]@{
        displayName      = $DisplayName
        alertTitle       = $AlertTitle
        alertDescription = $Template.alertDescription
        severity         = $Severity
        frequency        = $Frequency
        queryText        = $Query
    }
    if ($Template.recommendedActions) { $Clean.recommendedActions = $Template.recommendedActions }
    $Clean.tactics = $Parts.tactics
    $Clean.entityMappings = $Parts.entityMappings
    if ($Parts.customDetails) { $Clean.customDetails = $Parts.customDetails }

    [pscustomobject]$Clean
}
