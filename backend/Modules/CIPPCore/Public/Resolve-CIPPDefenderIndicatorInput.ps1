function Resolve-CIPPDefenderIndicatorInput {
    <#
    .SYNOPSIS
        Checks one Defender indicator type, action and list of values, and normalises the values
    .DESCRIPTION
        Returns @{ Error = 'message' } when the input is refused, otherwise @{ Values = <lowercased, unique values> }.
        Values may hold none only with -AllowNoValues.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        $IndicatorType,
        $Action,
        $Values,
        $Title,
        $Description,
        $Severity,
        $AcknowledgeAllow,
        [switch]$AllowNoValues
    )

    $ActionsByType = @{
        FileSha1              = @('Allowed', 'Audit', 'Warn', 'Block', 'BlockAndRemediate')
        FileSha256            = @('Allowed', 'Audit', 'Warn', 'Block', 'BlockAndRemediate')
        FileMd5               = @('Allowed', 'Audit', 'Warn', 'Block', 'BlockAndRemediate')
        CertificateThumbprint = @('Allowed', 'BlockAndRemediate')
        IpAddress             = @('Allowed', 'Audit', 'Warn', 'Block')
        Url                   = @('Allowed', 'Audit', 'Warn', 'Block')
        DomainName            = @('Allowed', 'Audit', 'Warn', 'Block')
    }

    if ($IndicatorType -isnot [string] -or $IndicatorType -cnotin @($ActionsByType.Keys)) {
        return @{ Error = 'IndicatorType must be FileSha1, FileSha256, FileMd5, CertificateThumbprint, IpAddress, Url or DomainName.' }
    }
    if ($Action -isnot [string] -or $Action -cnotin $ActionsByType[$IndicatorType]) {
        return @{ Error = "Action for $IndicatorType must be $($ActionsByType[$IndicatorType] -join ', ')." }
    }
    if ($Action -ceq 'Allowed' -and ($AcknowledgeAllow -isnot [bool] -or -not $AcknowledgeAllow)) {
        return @{ Error = 'acknowledgeAllow must be true to add Allowed indicators: Defender will trust these values on every device in the selected tenants.' }
    }
    if ($Title -isnot [string] -or [string]::IsNullOrWhiteSpace($Title)) {
        return @{ Error = 'Title is required.' }
    }
    if ($null -ne $Description -and $Description -isnot [string]) {
        return @{ Error = 'Description must be text.' }
    }
    if ($null -ne $Severity -and ($Severity -isnot [string] -or $Severity -cnotin 'Informational', 'Low', 'Medium', 'High')) {
        return @{ Error = 'Severity must be Informational, Low, Medium or High.' }
    }

    $Submitted = [System.Collections.Generic.List[string]]::new()
    $Seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    $Invalid = [System.Collections.Generic.List[string]]::new()
    foreach ($Entry in @($Values)) {
        if ($null -eq $Entry) { continue }
        if ($Entry -isnot [string]) { $Invalid.Add("$Entry"); continue }
        $Value = $Entry.Trim()
        if (-not $Value) { continue }
        $Valid = switch -CaseSensitive ($IndicatorType) {
            'FileSha1' { $Value -match '\A[0-9a-f]{40}\z' }
            'FileSha256' { $Value -match '\A[0-9a-f]{64}\z' }
            'FileMd5' { $Value -match '\A[0-9a-f]{32}\z' }
            'CertificateThumbprint' { $Value -match '\A[0-9a-f]{40}\z' }
            'IpAddress' {
                $Octet = '(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])'
                if ($Value -match "\A$Octet\.$Octet\.$Octet\.$Octet\z") {
                    $A, $B = [int]$Matches[1], [int]$Matches[2]
                    -not ($A -in 0, 10, 127 -or $A -ge 224 -or ($A -eq 100 -and $B -ge 64 -and $B -le 127) -or ($A -eq 169 -and $B -eq 254) -or ($A -eq 172 -and $B -ge 16 -and $B -le 31) -or ($A -eq 192 -and $B -eq 168) -or ($A -eq 192 -and $B -eq 0 -and [int]$Matches[3] -eq 0) -or ($A -eq 198 -and $B -in 18, 19))
                } else {
                    $Value -match '\A([0-9a-f]{4}:){7}[0-9a-f]{4}\z' -and $Value -notmatch '\A(00|f[c-f])'
                }
            }
            'Url' {
                $Uri = $null
                $Value -match '\Ahttps?://[^\s/?#]+[^\s]*\z' -and [uri]::TryCreate($Value, [System.UriKind]::Absolute, [ref]$Uri) -and $Uri.Host -and $Value -notmatch '%(?![0-9a-f]{2})'
            }
            'DomainName' { $Value -match '\A(?=.{1,253}\z)(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z](?:[a-z0-9-]{0,61}[a-z0-9])?\z' }
        }
        if (-not $Valid) { $Invalid.Add($Value); continue }
        $Value = $Value.ToLowerInvariant()
        if ($Seen.Add($Value)) { $Submitted.Add($Value) }
    }
    if ($Invalid.Count -gt 0) {
        $Hint = switch -CaseSensitive ($IndicatorType) {
            'FileSha1' { 'Enter SHA-1 hashes of 40 hexadecimal characters.' }
            'FileSha256' { 'Enter SHA-256 hashes of 64 hexadecimal characters.' }
            'FileMd5' { 'Enter MD5 hashes of 32 hexadecimal characters.' }
            'CertificateThumbprint' { 'Enter certificate SHA-1 thumbprints of 40 hexadecimal characters.' }
            'IpAddress' { 'Enter single public IPv4 addresses, or IPv6 addresses written in full as eight groups of four digits. Ranges, CIDR and private addresses are not accepted.' }
            'Url' { 'Enter full http:// or https:// URLs without spaces. Each percent sign must start a two-digit hexadecimal escape.' }
            'DomainName' { 'Enter domain names without http://, a path or wildcards.' }
        }
        return @{ Error = "These values are not valid $IndicatorType indicators: $(@($Invalid)[0..([Math]::Min(9, $Invalid.Count - 1))] -join ', '). $Hint" }
    }
    if ($Submitted.Count -gt 500 -or ($Submitted.Count -eq 0 -and -not $AllowNoValues)) {
        return @{ Error = if ($AllowNoValues) { 'Values must hold at most 500 different values.' } else { 'Values must hold between 1 and 500 different values.' } }
    }
    $Characters = 0
    foreach ($Value in $Submitted) { $Characters = $Characters + $Value.Length }
    if ($Characters -gt 100000) {
        return @{ Error = "These values hold $($Characters.ToString('N0', [cultureinfo]::InvariantCulture)) characters in total; one add takes up to 100,000. Split them into smaller adds." }
    }

    return @{ Values = $Submitted }
}
