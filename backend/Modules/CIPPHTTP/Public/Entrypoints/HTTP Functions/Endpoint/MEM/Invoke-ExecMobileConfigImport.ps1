function Invoke-ExecMobileConfigImport {
    <#
    .FUNCTIONALITY
        Entrypoint,AnyTenant
    .ROLE
        Endpoint.MEM.ReadWrite
    .SYNOPSIS
        Convert a macOS configuration profile into an Intune settings catalog policy
    .DESCRIPTION
        Converts an uploaded .mobileconfig file (XML or signed) into a macOS settings catalog policy. Payloads the
        settings catalog cannot hold in full are returned unchanged as a custom configuration profile. Returns both
        with every setting that moved and every key that could not; nothing is saved or deployed.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $APIName = $Request.Params.CIPPEndpoint
    $Headers = $Request.Headers
    # The .mobileconfig file, base64 encoded
    $Content = $Request.Body.content
    $FileName = $Request.Body.fileName

    if (-not $Content) {
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = @{ Results = 'Upload a macOS configuration profile (.mobileconfig).' } })
    }
    try { $Bytes = [Convert]::FromBase64String($Content) } catch {
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = @{ Results = 'The uploaded file could not be read. Upload the profile again.' } })
    }

    try {
        $Converted = ConvertFrom-CIPPMobileConfig -Bytes $Bytes -FileName $FileName
        $Results = [PSCustomObject]@{
            displayName  = $Converted.displayName
            fileName     = $FileName
            payloadCount = $Converted.payloadCount
            catalog      = $Converted.catalog
            custom       = $Converted.custom
            payloads     = $Converted.payloads
            migrated     = $Converted.migrated
            notMigrated  = $Converted.notMigrated
        }
        $Moved = @($Converted.payloads.Where({ $_.result -eq 'Settings catalog' })).Count
        Write-LogMessage -headers $Headers -API $APIName -tenant 'Global' -message "Converted configuration profile '$($Converted.displayName)': $Moved of $($Converted.payloadCount) payloads can move to the settings catalog" -Sev Info
        $StatusCode = [HttpStatusCode]::OK
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        $StatusCode = Get-CippErrorStatusCode -ErrorRecord $_
        $Results = "Could not convert the configuration profile $FileName : $($ErrorMessage.NormalizedError)"
        Write-LogMessage -headers $Headers -API $APIName -tenant 'Global' -message $Results -Sev $(if ([int]$StatusCode -ge 500) { 'Error' } else { 'Warning' }) -LogData $ErrorMessage
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = @{ Results = $Results }
        })
}
