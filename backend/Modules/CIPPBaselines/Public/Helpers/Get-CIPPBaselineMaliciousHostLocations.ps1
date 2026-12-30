function Get-CIPPBaselineMaliciousHostLocations {
    <#
    .SYNOPSIS
        Lists the named locations the BlockMaliciousHosts baseline wants in a tenant, built from the
        block lists in Config/MaliciousHostLists, and how each compares to the tenant's own.
    .DESCRIPTION
        A named location holds at most 2000 ranges, so a list becomes one location per 2000 ranges.
        ExcludeIPs become the 'Excluded from malicious policy' location. Each row carries the id of
        the tenant's location with that name and whether its ranges already match. Leftover holds the
        tenant's block locations for lists that are no longer selected.

        Lists come from https://github.com/gripebomb/m365-entra-ip-block-lists and Spamhaus DROP,
        (c) The Spamhaus Project; Config/MaliciousHostLists/manifest.json has the details.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        [string[]]$Lists = @(),
        [string[]]$ExcludeIPs = @(),
        $TenantLocations = @(),
        [string]$ListPath = (Join-Path $env:CIPPRootPath 'Config\MaliciousHostLists')
    )

    $Prefix = 'CIPP Malicious hosts - '
    $Manifest = Get-Content -Path (Join-Path $ListPath 'manifest.json') -Raw -ErrorAction Stop | ConvertFrom-Json
    $Wanted = [System.Collections.Generic.List[object]]::new()

    foreach ($Key in $Lists) {
        $Entry = $Manifest.lists.$Key
        if (-not $Entry) { throw [System.ArgumentException]::new("'$Key' is not one of the block lists that ship with CIPP (version $($Manifest.version)). Pick the list again in the baseline.") }
        $Ranges = [System.IO.File]::ReadAllLines((Join-Path $ListPath "$Key.txt"))
        for ($i = 0; $i -lt $Ranges.Count; $i += 2000) {
            $Wanted.Add([PSCustomObject]@{
                    Name     = "$Prefix$($Entry.label) $([int]($i / 2000) + 1)"
                    Exclude  = $false
                    Ranges   = [string[]]$Ranges[$i..([Math]::Min($i + 1999, $Ranges.Count - 1))]
                    Id       = $null
                    UpToDate = $false
                })
        }
    }

    $Excluded = @(foreach ($Ip in $ExcludeIPs) {
            $Text = "$Ip".Trim()
            if (-not $Text) { continue }
            if ($Text.Contains('/')) { $Text } elseif ($Text.Contains(':')) { "$Text/128" } else { "$Text/32" }
        })
    if ($Excluded.Count -gt 0) {
        $Wanted.Add([PSCustomObject]@{ Name = 'Excluded from malicious policy'; Exclude = $true; Ranges = [string[]]$Excluded; Id = $null; UpToDate = $false })
    }

    $ByName = @{}
    foreach ($Location in $Wanted) { $ByName[$Location.Name] = $Location }
    $Leftover = [System.Collections.Generic.List[object]]::new()
    foreach ($Live in $TenantLocations) {
        $Location = $ByName["$($Live.displayName)"]
        if (-not $Location) {
            if ("$($Live.displayName)".StartsWith($Prefix)) { $Leftover.Add($Live) }
            continue
        }
        $Location.Id = "$($Live.id)"
        $LiveRanges = @($Live.ipRanges)
        if ($LiveRanges.Count -ne $Location.Ranges.Count) { continue }
        $Set = [System.Collections.Generic.HashSet[string]]::new($Location.Ranges, [System.StringComparer]::OrdinalIgnoreCase)
        $Location.UpToDate = $true
        foreach ($Range in $LiveRanges) {
            if (-not $Set.Contains("$($Range.cidrAddress)")) { $Location.UpToDate = $false; break }
        }
    }

    [PSCustomObject]@{
        ListVersion = "$($Manifest.version)"
        Locations   = @($Wanted)
        Leftover    = @($Leftover)
    }
}
