function Get-CippIocIndicatorSummary {
    <#
    .SYNOPSIS
        Says what an IOC lookup looks for, such as "12 IP addresses, 1 app id".
    .PARAMETER Indicators
        The lookup's indicators, each with a Type of IP, Range, UserAgent, AppId or AppName.
    #>
    [CmdletBinding()]
    param([object[]]$Indicators = @())

    $Counts = @{}
    foreach ($Indicator in $Indicators) { $Counts[[string]$Indicator.Type] = 1 + [int]$Counts[[string]$Indicator.Type] }
    @(
        if ($Counts.IP -eq 1) { '1 IP address' } elseif ($Counts.IP) { "$($Counts.IP) IP addresses" }
        if ($Counts.Range -eq 1) { '1 IP range' } elseif ($Counts.Range) { "$($Counts.Range) IP ranges" }
        if ($Counts.UserAgent -eq 1) { '1 user agent' } elseif ($Counts.UserAgent) { "$($Counts.UserAgent) user agents" }
        if ($Counts.AppId -eq 1) { '1 app id' } elseif ($Counts.AppId) { "$($Counts.AppId) app ids" }
        if ($Counts.AppName -eq 1) { '1 app name' } elseif ($Counts.AppName) { "$($Counts.AppName) app names" }
    ) -join ', '
}
