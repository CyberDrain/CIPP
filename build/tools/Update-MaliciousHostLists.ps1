<#
.SYNOPSIS
    Refreshes the IP block lists bundled in backend/Config/MaliciousHostLists.
.DESCRIPTION
    Downloads each list the "Block known malicious hosts" baseline can block, keeps the ranges a
    Microsoft Entra named location accepts and writes one <key>.txt per list plus manifest.json,
    which records where each list came from, its licence, its size and its SHA-256.

    Sources:
      - https://github.com/gripebomb/m365-entra-ip-block-lists (MIT), one list per provider
      - Spamhaus DROP and DROPv6, (c) The Spamhaus Project, https://www.spamhaus.org/blocklists/do-not-route-or-peer/

    Run it before a release, at most once a day (Spamhaus asks for that).
.EXAMPLE
    pwsh build/tools/Update-MaliciousHostLists.ps1
#>
[CmdletBinding()]
param(
    [string]$OutputPath = (Join-Path $PSScriptRoot '../../backend/Config/MaliciousHostLists')
)

$ErrorActionPreference = 'Stop'
$Repo = 'gripebomb/m365-entra-ip-block-lists'
$Labels = [ordered]@{
    'aws'            = 'Amazon Web Services (AWS)'
    'digitalocean'   = 'DigitalOcean'
    'hetzner'        = 'Hetzner'
    'hostinger'      = 'Hostinger'
    'linode'         = 'Linode (Akamai)'
    'ovh'            = 'OVH'
    'protonvpn'      = 'Proton VPN'
    'tor-exit-nodes' = 'Tor exit nodes'
    'vpn'            = 'Commercial VPN providers'
    'vultr'          = 'Vultr'
}

# Entra accepts IPv4 /9 to /32 and IPv6 /8 to /128, and refuses private and reserved IPv4 ranges.
$Reserved = '^(0|10|127|22[4-9]|23\d|24\d|25[0-5])\.|^169\.254\.|^192\.168\.|^172\.(1[6-9]|2\d|3[01])\.|^100\.(6[4-9]|[7-9]\d|1[01]\d|12[0-7])\.'
function ConvertTo-EntraRange {
    param([string[]]$Lines)
    $Seen = [System.Collections.Generic.HashSet[string]]::new()
    $Skipped = 0
    $Ranges = foreach ($Line in $Lines) {
        $Text = $Line.Trim()
        if (-not $Text -or $Text.StartsWith('#') -or $Text.StartsWith(';')) { continue }
        $Parts = $Text.Split('/')
        $Address = $null
        if (-not [System.Net.IPAddress]::TryParse($Parts[0], [ref]$Address)) { $Skipped++; continue }
        $IsV4 = $Address.AddressFamily -eq 'InterNetwork'
        $Prefix = if ($Parts.Count -gt 1) { [int]$Parts[1] } elseif ($IsV4) { 32 } else { 128 }
        if (($IsV4 -and ($Prefix -lt 9 -or $Prefix -gt 32)) -or (-not $IsV4 -and ($Prefix -lt 8 -or $Prefix -gt 128))) { $Skipped++; continue }
        # Zero the host bits, so the range is stored the way Graph returns it.
        $Bytes = $Address.GetAddressBytes()
        for ($i = 0; $i -lt $Bytes.Count; $i++) {
            $Bits = [Math]::Max(0, [Math]::Min(8, $Prefix - ($i * 8)))
            $Bytes[$i] = $Bytes[$i] -band (0xFF -shl (8 - $Bits) -band 0xFF)
        }
        $Range = '{0}/{1}' -f [System.Net.IPAddress]::new($Bytes), $Prefix
        if ($IsV4 -and $Range -match $Reserved) { $Skipped++; continue }
        if ($Seen.Add($Range)) { $Range }
    }
    [PSCustomObject]@{ Ranges = @($Ranges); Skipped = $Skipped }
}

$null = New-Item -ItemType Directory -Path $OutputPath -Force
$Commit = (Invoke-RestMethod -Uri "https://api.github.com/repos/$Repo/commits/main" -Headers @{ 'User-Agent' = 'CIPP-build' }).sha
$Metadata = Invoke-RestMethod -Uri "https://raw.githubusercontent.com/$Repo/$Commit/metadata.json"
$Lists = [ordered]@{}

foreach ($Key in $Labels.Keys) {
    $Url = "https://raw.githubusercontent.com/$Repo/$Commit/lists/providers/$Key.txt"
    $Result = ConvertTo-EntraRange -Lines ((Invoke-RestMethod -Uri $Url) -split "`n")
    $Lists[$Key] = [ordered]@{
        label           = $Labels[$Key]
        source          = $Url
        upstreamSource  = $Metadata.providers.$Key.source
        upstreamUpdated = $Metadata.providers.$Key.last_updated
        licence         = 'MIT, (c) gripebomb'
        skipped         = $Result.Skipped
        ranges          = $Result.Ranges
    }
}

$Drop = foreach ($Url in 'https://www.spamhaus.org/drop/drop_v4.json', 'https://www.spamhaus.org/drop/drop_v6.json') {
    foreach ($Line in ((Invoke-WebRequest -Uri $Url -UserAgent 'CIPP-build').Content -split "`n")) {
        if (-not $Line.Trim()) { continue }
        $Entry = $Line | ConvertFrom-Json
        if ($Entry.cidr) { $Entry.cidr }
    }
}
$Result = ConvertTo-EntraRange -Lines @($Drop)
$Lists['spamhaus'] = [ordered]@{
    label           = 'Spamhaus DROP (hijacked and criminal networks)'
    source          = 'https://www.spamhaus.org/drop/drop_v4.json and drop_v6.json'
    upstreamSource  = 'https://www.spamhaus.org/blocklists/do-not-route-or-peer/'
    upstreamUpdated = (Get-Date).ToUniversalTime().ToString('yyyy-MM-dd')
    licence         = "(c) $((Get-Date).Year) The Spamhaus Project SLU. Use is subject to https://www.spamhaus.org/blocklists/drop-fair-use-policy/"
    skipped         = $Result.Skipped
    ranges          = $Result.Ranges
}

$Manifest = [ordered]@{
    version = (Get-Date).ToUniversalTime().ToString('yyyy.MM.dd')
    lists   = [ordered]@{}
}
foreach ($Key in $Lists.Keys) {
    $List = $Lists[$Key]
    if ($List.ranges.Count -eq 0) { throw "The $Key list came back empty; nothing was written for it." }
    $File = Join-Path $OutputPath "$Key.txt"
    [System.IO.File]::WriteAllText($File, (($List.ranges -join "`n") + "`n"), [System.Text.UTF8Encoding]::new($false))
    $Manifest.lists[$Key] = [ordered]@{
        label           = $List.label
        source          = $List.source
        upstreamSource  = $List.upstreamSource
        upstreamUpdated = $List.upstreamUpdated
        licence         = $List.licence
        count           = $List.ranges.Count
        sha256          = (Get-FileHash -Path $File -Algorithm SHA256).Hash
    }
    Write-Host ('{0,-16} {1,6} ranges, {2} skipped' -f $Key, $List.ranges.Count, $List.skipped)
}
[System.IO.File]::WriteAllText((Join-Path $OutputPath 'manifest.json'), (($Manifest | ConvertTo-Json -Depth 5) + "`n"), [System.Text.UTF8Encoding]::new($false))
