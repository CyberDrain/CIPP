function Resolve-CIPPAppleProfilePayload {
    <#
    .SYNOPSIS
        Render string values inside an Intune Apple XML profile for a single tenant.
    .DESCRIPTION
        Called only for Intune policy JSON. Preserve opaque profiles and unchanged bytes.
        Resolve each distinct token as plain text, never as XML or a JSON literal.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Text,
        [Parameter(Mandatory)][string]$TenantFilter
    )

    $Policy = ConvertFrom-Json -InputObject $Text -Depth 100 -ErrorAction Stop
    $Field = switch ($Policy.'@odata.type') {
        '#microsoft.graph.macOSCustomConfiguration' { 'payload' }
        '#microsoft.graph.iosCustomConfiguration' { 'payload' }
        '#microsoft.graph.macOSCustomAppConfiguration' { 'configurationXml' }
        default { return $Text }
    }
    $Encoded = $Policy.$Field
    # Whole-field CIPP variables belong to the outer JSON pass.
    if (-not $Encoded -or $Encoded -match '^%[^%]+%$') { return $Text }
    $Utf8 = [System.Text.UTF8Encoding]::new($false, $true)
    try {
        $Bytes = [Convert]::FromBase64String($Encoded)
    } catch {
        throw 'Invalid Base64 in the Apple policy payload.'
    }
    try {
        $Xml = $Utf8.GetString($Bytes).TrimStart([char]0xFEFF)
    } catch {
        # Signed CMS and binary plists are opaque.
        return $Text
    }
    if (-not $Xml.Contains('%') -or $Xml -notmatch '^\s*<') { return $Text }
    $Fragment = $Field -eq 'configurationXml' -and $Xml -match '^\s*<key>'
    if ($Fragment) { $Xml = "<dict>$Xml</dict>" }

    # Keep the ordinary Apple plist DOCTYPE. Never fetch the DTD or accept an internal subset.
    if ($Xml -match '<!DOCTYPE[^>]*\[') { throw 'Invalid Apple XML template. Remove inline DTD declarations.' }
    $Settings = [System.Xml.XmlReaderSettings]::new()
    $Settings.XmlResolver = $null
    $Settings.DtdProcessing = [System.Xml.DtdProcessing]::Parse
    $Settings.MaxCharactersFromEntities = 1024
    $Document = [System.Xml.XmlDocument]::new()
    $Document.XmlResolver = $null
    $Document.PreserveWhitespace = $true
    $Reader = [System.Xml.XmlReader]::Create([System.IO.StringReader]::new($Xml), $Settings)
    try {
        $Document.Load($Reader)
        if ($Document.DocumentType.InternalSubset -or $Document.DocumentElement.Name -notin 'plist', 'dict') {
            throw 'Unsupported plist structure.'
        }
    } catch {
        throw 'Invalid Apple XML template. Check the plist structure and remove inline DTD declarations.'
    } finally {
        $Reader.Dispose()
    }

    $Values = @{}
    # Leave Apple account placeholders and percent-encoded URLs alone.
    $Pattern = [regex]'%(?![A-Fa-f][0-9A-Fa-f]%[0-9a-fA-F]{2})[A-Za-z_][A-Za-z0-9_.()-]*%'
    foreach ($Node in $Document.SelectNodes('//string[not(*)]')) {
        $Original = $Node.InnerText
        if (-not $Original.Contains('%')) { continue }
        $Rendered = $Original
        foreach ($Found in $Pattern.Matches($Original)) {
            $Token = $Found.Value
            if ($Token -in '%short_name%', '%long_name%', '%email%', '%username%', '%uuid%', '%serial%', '%computername%', '%hardwareuuid%', '%MACAddress%', '%localhostname%') { continue }
            if (-not $Values.ContainsKey($Token)) {
                $Value = Get-CIPPTextReplacement -TenantFilter $TenantFilter -Text $Token
                if ([string]::IsNullOrWhiteSpace($Value) -or $Pattern.IsMatch($Value)) {
                    throw "Missing or unresolved Apple profile variable $Token."
                }
                $Values[$Token] = [string]$Value
            }
            $Rendered = $Rendered.Replace($Token, $Values[$Token])
        }
        if ($Rendered -cne $Original) {
            try {
                $Node.InnerText = [System.Xml.XmlConvert]::VerifyXmlChars($Rendered)
            } catch {
                throw 'An Apple profile variable contains invalid XML characters.'
            }
        }
    }
    if (-not $Values.Count) { return $Text }
    $Result = if ($Fragment) { $Document.DocumentElement.InnerXml } else { $Document.OuterXml }
    $Policy.$Field = [Convert]::ToBase64String($Utf8.GetBytes($Result))
    return ConvertTo-Json -InputObject $Policy -Depth 100 -Compress
}
