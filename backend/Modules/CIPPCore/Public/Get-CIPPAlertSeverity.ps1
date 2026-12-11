function Get-CIPPAlertSeverity {
    <#
    .SYNOPSIS
        Returns the severity an alert goes out with, after its escalation steps are applied.
    .DESCRIPTION
        Picks the highest step whose count the occurrences have reached. Escalation only ever raises the
        configured severity, never lowers it.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        [string]$Severity,
        # The stored escalation JSON (see ConvertTo-CIPPAlertEscalation).
        [string]$Escalation,
        [int]$Occurrences
    )

    $Order = 'Informational', 'Low', 'Medium', 'High', 'Critical'
    $Result = $Severity
    $Steps = try { @(($Escalation | ConvertFrom-Json -ErrorAction Stop).Steps) } catch { @() }
    foreach ($Step in $Steps) {
        if ($Occurrences -ge [int]$Step.Count -and $Order.IndexOf([string]$Step.Severity) -gt $Order.IndexOf($Result)) {
            $Result = [string]$Step.Severity
        }
    }
    return $Result
}
