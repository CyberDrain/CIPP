function Get-CIPPAccountMonitorRules {
    <#
    .SYNOPSIS
        Reads Config/AccountMonitorRules.json, kept for an hour per process.
    .DESCRIPTION
        The file ships with the app and is read on every Account Monitoring pass, so the parsed rules are shared. Callers read them and do not change them.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param()

    if ($null -ne $script:AccountMonitorRulesMemo -and $script:AccountMonitorRulesMemo.Expires -gt [datetime]::UtcNow) { return $script:AccountMonitorRulesMemo.Rules }
    $Rules = [System.IO.File]::ReadAllText((Join-Path $env:CIPPRootPath 'Config/AccountMonitorRules.json')) | ConvertFrom-Json
    $script:AccountMonitorRulesMemo = @{ Expires = [datetime]::UtcNow.AddHours(1); Rules = $Rules }
    $Rules
}
