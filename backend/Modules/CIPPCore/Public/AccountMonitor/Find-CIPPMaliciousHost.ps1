function Find-CIPPMaliciousHost {
    <#
    .SYNOPSIS
        Returns the first block list in Config\MaliciousHostLists that contains an address, or $null.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory = $true)][string]$Address,
        [Parameter(Mandatory = $true)][string[]]$Lists
    )

    $Parsed = $null
    if (-not [System.Net.IPAddress]::TryParse($Address, [ref]$Parsed)) { return $null }
    $IsV4 = $Parsed.AddressFamily -eq 'InterNetwork'
    if ($IsV4) {
        $Bytes = $Parsed.GetAddressBytes()
        $Value = ([uint64]$Bytes[0] -shl 24) + ([uint64]$Bytes[1] -shl 16) + ([uint64]$Bytes[2] -shl 8) + [uint64]$Bytes[3]
    }

    if (-not $script:CippMaliciousHostIndex) { $script:CippMaliciousHostIndex = @{} }
    foreach ($List in $Lists) {
        $Index = $script:CippMaliciousHostIndex[$List]
        if (-not $Index) {
            $Index = @{ V4 = @{}; V6 = [System.Collections.Generic.List[System.Net.IPNetwork]]::new() }
            foreach ($Line in [System.IO.File]::ReadAllLines((Join-Path $env:CIPPRootPath "Config\MaliciousHostLists\$List.txt"))) {
                $Range = $Line.Trim()
                if (-not $Range -or $Range.StartsWith('#')) { continue }
                if ($Range.Contains(':')) {
                    $Index.V6.Add([System.Net.IPNetwork]::Parse($(if ($Range.Contains('/')) { $Range } else { "$Range/128" })))
                    continue
                }
                $Parts = $Range.Split('/')
                $Length = if ($Parts.Count -gt 1) { [int]$Parts[1] } else { 32 }
                $Octets = $Parts[0].Split('.')
                $Start = ([uint64]$Octets[0] -shl 24) + ([uint64]$Octets[1] -shl 16) + ([uint64]$Octets[2] -shl 8) + [uint64]$Octets[3]
                if (-not $Index.V4[$Length]) { $Index.V4[$Length] = [System.Collections.Generic.HashSet[uint64]]::new() }
                $Size = [uint64]1 -shl (32 - $Length)
                $null = $Index.V4[$Length].Add($Start - ($Start % $Size))
            }
            $script:CippMaliciousHostIndex[$List] = $Index
        }

        if ($IsV4) {
            foreach ($Length in $Index.V4.Keys) {
                $Size = [uint64]1 -shl (32 - $Length)
                if ($Index.V4[$Length].Contains($Value - ($Value % $Size))) { return $List }
            }
        } else {
            foreach ($Network in $Index.V6) {
                if ($Network.Contains($Parsed)) { return $List }
            }
        }
    }
    return $null
}
