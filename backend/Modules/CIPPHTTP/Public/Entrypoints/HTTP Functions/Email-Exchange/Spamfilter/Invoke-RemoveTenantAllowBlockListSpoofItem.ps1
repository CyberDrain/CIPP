function Invoke-RemoveTenantAllowBlockListSpoofItem {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        Exchange.SpamFilter.ReadWrite
    .DESCRIPTION
        Removes a spoofed sender pair from the Exchange Online tenant allow/block list.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $APIName = $Request.Params.CIPPEndpoint
    $Headers = $Request.Headers

    $TenantFilter = $Request.Body.tenantFilter
    # The Identity of the pair, as ListTenantAllowBlockListSpoofItems returns it
    $Identity = $Request.Body.Identity
    # Only used to name the pair in the result and the logbook
    $Pair = if ($Request.Body.SpoofedUser) { "$($Request.Body.SpoofedUser) sent by $($Request.Body.SendingInfrastructure)" } else { $Identity }

    if (-not $Request.Body.Identity) {
        return ([HttpResponseContext]@{
                StatusCode = [HttpStatusCode]::BadRequest
                Body       = @{ Results = 'Identity is required' }
            })
    }

    try {
        $null = New-ExoRequest -tenantid $TenantFilter -cmdlet 'Remove-TenantAllowBlockListSpoofItems' -cmdParams @{
            Identity = 'default'
            Ids      = @($Identity)
        }
        $Result = "Removed the spoofed sender pair $Pair."
        Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message $Result -Sev 'Info'
        $StatusCode = [HttpStatusCode]::OK
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        $Result = "Failed to remove the spoofed sender pair $Pair. Error: $($ErrorMessage.NormalizedError)"
        Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message $Result -Sev 'Error' -LogData $ErrorMessage
        $StatusCode = Get-CippErrorStatusCode -ErrorRecord $_
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = @{ Results = $Result }
        })
}
