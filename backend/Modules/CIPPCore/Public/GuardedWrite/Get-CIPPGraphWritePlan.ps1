function Get-CIPPGraphWritePlan {
    <#
    .SYNOPSIS
        Accepts a Graph write only when the method, path, and API version are on the allowlist.
    .DESCRIPTION
        oauth2PermissionGrants accept consentType Principal only. AllPrincipals is refused.
        Anything else returns Allowed false for a 403.
    #>
    [CmdletBinding()]
    param(
        [string]$Method,
        [string]$Path,
        [string]$ApiVersion,
        $Body,
        $Allowlist
    )

    $MethodName = ([string]$Method).ToUpperInvariant()
    $Relative = ([string]$Path).Trim().TrimStart('/')
    $Version = if ([string]::IsNullOrWhiteSpace($ApiVersion)) { 'v1.0' } else { [string]$ApiVersion }
    
    if (-not ([string]::Equals($Version, 'v1.0', [System.StringComparison]::Ordinal) -or [string]::Equals($Version, 'beta', [System.StringComparison]::Ordinal))) {
        return [pscustomobject]@{ Allowed = $false; Reason = "ApiVersion '$Version' is not allowed." }
    }
    
    if ($Relative -match '[\x00-\x1F\x7F\s\\?#%]|\.\.|\/{2,}') {
        return [pscustomobject]@{ Allowed = $false; Reason = 'Path contains invalid characters or patterns (whitespace, control characters, backslash, query, fragment, percent-encoding, path traversal, or double-slash).' }
    }
    if (-not $Allowlist) {
        $HelperPath = Join-Path $PSScriptRoot '../../Private/Resolve-CIPPGuardedWriteConfigPath.ps1'
        if (Test-Path -LiteralPath $HelperPath) {
            . $HelperPath
        }
        $ConfigPath = Resolve-CIPPGuardedWriteConfigPath -RelativePath 'GuardedWrites/GraphAllowlist.json' -PSScriptRoot $PSScriptRoot
        try {
            $Allowlist = Get-Content -LiteralPath $ConfigPath -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
        } catch {
            throw "Failed to load or parse GuardedWrite allowlist from '$ConfigPath': $($_.Exception.Message)"
        }
    }

    $Match = $null
    foreach ($Rule in @($Allowlist)) {
        $Versions = @($Rule.apiVersion)
        if ($Rule.method -eq $MethodName -and $Version -in $Versions -and $Relative -cmatch $Rule.path) {
            $Match = $Rule
            break
        }
    }
    if (-not $Match) {
        return [pscustomobject]@{ Allowed = $false; Reason = "Graph $MethodName $Relative is not on the allowlist." }
    }
    
    $UriString = "https://graph.microsoft.com/$Version/$Relative"
    $ParsedUri = $null
    if (-not [uri]::TryCreate($UriString, [System.UriKind]::Absolute, [ref]$ParsedUri)) {
        return [pscustomobject]@{ Allowed = $false; Reason = 'Failed to parse URI.' }
    }
    
    if (-not [string]::Equals($ParsedUri.Scheme, 'https', [System.StringComparison]::Ordinal)) {
        return [pscustomobject]@{ Allowed = $false; Reason = 'URI scheme must be https.' }
    }
    if (-not [string]::Equals($ParsedUri.Host, 'graph.microsoft.com', [System.StringComparison]::Ordinal)) {
        return [pscustomobject]@{ Allowed = $false; Reason = 'URI host must be graph.microsoft.com.' }
    }
    if (-not [string]::IsNullOrEmpty($ParsedUri.Query)) {
        return [pscustomobject]@{ Allowed = $false; Reason = 'URI must not contain query string.' }
    }
    if (-not [string]::IsNullOrEmpty($ParsedUri.Fragment)) {
        return [pscustomobject]@{ Allowed = $false; Reason = 'URI must not contain fragment.' }
    }
    
    $NormalizedRelative = $ParsedUri.AbsolutePath.TrimStart('/')
    $ExpectedPrefix = "$Version/"
    if (-not $NormalizedRelative.StartsWith($ExpectedPrefix, [System.StringComparison]::Ordinal)) {
        return [pscustomobject]@{ Allowed = $false; Reason = 'URI path does not start with expected version prefix.' }
    }
    
    $NormalizedPath = $NormalizedRelative.Substring($ExpectedPrefix.Length)
    if (-not [string]::Equals($NormalizedPath, $Relative, [System.StringComparison]::Ordinal)) {
        return [pscustomobject]@{ Allowed = $false; Reason = 'URI normalization detected - path traversal or character encoding detected.' }
    }
    
    if (-not ($NormalizedPath -cmatch $Match.path)) {
        return [pscustomobject]@{ Allowed = $false; Reason = 'Normalized path does not match allowlist pattern.' }
    }

    $WriteBody = $Body
    if ($NormalizedPath -cmatch '^oauth2PermissionGrants') {
        $Consent = [string]$Body.consentType
        if ([string]::IsNullOrWhiteSpace($Consent)) { $Consent = 'Principal' }
        if ($Consent -ne 'Principal') {
            return [pscustomobject]@{ Allowed = $false; Reason = 'consentType must be Principal.' }
        }
        if ($Body -is [System.Collections.IDictionary]) {
            $WriteBody = @{} + $Body
            $WriteBody.consentType = $Consent
        }
    }

    $UseAsApp = $true
    if ([string]::Equals($NormalizedPath, 'policies/authorizationPolicy', [System.StringComparison]::Ordinal)) {
        $UseAsApp = $false
        if ($null -eq $Body) {
            return [pscustomobject]@{ Allowed = $false; Reason = 'Body must be a non-null object for policies/authorizationPolicy.' }
        }
        
        $Keys = @()
        if ($Body -is [System.Collections.IDictionary]) {
            $Keys = @($Body.Keys)
        } elseif ($Body -is [PSCustomObject]) {
            $Keys = @($Body.PSObject.Properties | Where-Object { $_.MemberType -eq 'NoteProperty' } | ForEach-Object { $_.Name })
        } else {
            return [pscustomobject]@{ Allowed = $false; Reason = 'Body must be a non-null object for policies/authorizationPolicy.' }
        }
        
        if ($Keys.Count -eq 0) {
            return [pscustomobject]@{ Allowed = $false; Reason = 'Body must contain the allowedToUseSSPR field for policies/authorizationPolicy.' }
        }
        $ExactKey = $Keys | Where-Object { [string]::Equals([string]$_, 'allowedToUseSSPR', [System.StringComparison]::Ordinal) }
        if ($Keys.Count -ne 1 -or -not $ExactKey) {
            $UnknownKeys = $Keys | Where-Object { -not [string]::Equals([string]$_, 'allowedToUseSSPR', [System.StringComparison]::Ordinal) }
            if ($UnknownKeys) {
                return [pscustomobject]@{ Allowed = $false; Reason = "policies/authorizationPolicy only accepts allowedToUseSSPR. Unknown or disallowed fields: $($UnknownKeys -join ', ')." }
            } else {
                return [pscustomobject]@{ Allowed = $false; Reason = 'policies/authorizationPolicy requires exactly one field: allowedToUseSSPR (exact case-sensitive match).' }
            }
        }
        
        if ($Body -is [System.Collections.IDictionary]) {
            $Value = $Body[$ExactKey]
        } else {
            $Value = $Body.$ExactKey
        }
        
        if ($Value -isnot [bool]) {
            $TypeName = if ($null -eq $Value) { 'null' } else { $Value.GetType().Name }
            return [pscustomobject]@{ Allowed = $false; Reason = "allowedToUseSSPR must be a boolean (true or false). Received: $TypeName." }
        }
        $WriteBody = @{ allowedToUseSSPR = [bool]$Value }
    }

    return [pscustomobject]@{
        Allowed = $true
        Reason  = $null
        Method  = $MethodName
        Uri     = $ParsedUri.AbsoluteUri
        Body    = $WriteBody
        AsApp   = $UseAsApp
    }
}
