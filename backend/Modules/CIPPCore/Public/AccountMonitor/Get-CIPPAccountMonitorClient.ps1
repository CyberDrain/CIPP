function Get-CIPPAccountMonitorClient {
    <#
    .SYNOPSIS
        Names the client behind a sign-in as "os/app" without versions, such as "windows/edge" or "/axios".
    .DESCRIPTION
        Uses the browser Microsoft recognised, or the product name at the start of the user agent when it recognised none.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        [string]$OS,
        [string]$Browser,
        [string]$UserAgent
    )

    $App = ($Browser -replace '[^A-Za-z]', '').ToLowerInvariant()
    if ($App -in '', 'other', 'unknown' -and $UserAgent -match '^\s*([A-Za-z][A-Za-z0-9_-]*)') { $App = $Matches[1].ToLowerInvariant() }
    if ($App -in '', 'other', 'unknown') { return '' }
    '{0}/{1}' -f ($OS -replace '[^A-Za-z]', '').ToLowerInvariant(), $App
}
