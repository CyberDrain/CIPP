function Get-BreachInfo {
    [CmdletBinding()]
    param(
        [Parameter()]
        $TenantFilter,
        [Parameter()]$Domain

    )
    $TransientStatusCodes = @(429, 502, 503, 504)
    $MaxAttempts = 4

    $Uris = if ($TenantFilter) {
        foreach ($TenantDomain in New-GraphGetRequest -uri 'https://graph.microsoft.com/beta/domains' -tenantid $TenantFilter) {
            "https://geoipdb.azurewebsites.net/api/Breach?func=domain&domain=$($TenantDomain.id)"
        }
    } else {
        "https://geoipdb.azurewebsites.net/api/Breach?func=domain&domain=$($Domain)&format=breachlist"
    }

    # A lookup that keeps failing must throw: the breach alert resolves whatever a run does not hand it
    $Data = foreach ($Uri in $Uris) {
        for ($Attempt = 1; $Attempt -le $MaxAttempts; $Attempt++) {
            try {
                Invoke-RestMethod -Uri $Uri
                break
            } catch {
                $StatusCode = [int]$_.Exception.Response.StatusCode
                if ($Attempt -ge $MaxAttempts -or $StatusCode -notin $TransientStatusCodes) { throw }
                $DelayMs = [int]([math]::Pow(2, $Attempt) * 1000) + (Get-Random -Minimum 0 -Maximum 2000)
                Write-Information "Breach lookup returned $StatusCode, retrying in $DelayMs ms (attempt $Attempt of $MaxAttempts)"
                Start-Sleep -Milliseconds $DelayMs
            }
        }
    }
    return $Data
}
