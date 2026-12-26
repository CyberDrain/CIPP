function Invoke-EditTenantAllowBlockListSpoofItem {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        Exchange.SpamFilter.ReadWrite
    .DESCRIPTION
        Changes a spoofed sender pair of the Exchange Online tenant allow/block list between Allow and Block.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $APIName = $Request.Params.CIPPEndpoint
    $Headers = $Request.Headers

    $TenantFilter = $Request.Body.tenantFilter
    # The Identity of the pair, as ListTenantAllowBlockListSpoofItems returns it
    $Identity = $Request.Body.Identity
    # Allow or Block
    $Action = [string]$Request.Body.Action
    # Only used to name the pair in the result and the logbook
    $Pair = if ($Request.Body.SpoofedUser) { "$($Request.Body.SpoofedUser) sent by $($Request.Body.SendingInfrastructure)" } else { $Identity }

    if (-not $Request.Body.Identity) {
        return ([HttpResponseContext]@{
                StatusCode = [HttpStatusCode]::BadRequest
                Body       = @{ Results = 'Identity is required' }
            })
    }
    if ($Action -notin @('Allow', 'Block')) {
        return ([HttpResponseContext]@{
                StatusCode = [HttpStatusCode]::BadRequest
                Body       = @{ Results = 'Choose whether the pair is allowed or blocked.' }
            })
    }

    try {
        $null = New-ExoRequest -tenantid $TenantFilter -cmdlet 'Set-TenantAllowBlockListSpoofItems' -cmdParams @{
            Identity = 'default'
            Ids      = @($Identity)
            Action   = $Action
        }
        $Result = "Set the spoofed sender pair $Pair to $($Action.ToLower())."
        Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message $Result -Sev 'Info'
        $StatusCode = [HttpStatusCode]::OK
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        $Result = "Failed to set the spoofed sender pair $Pair to $($Action.ToLower()). Error: $($ErrorMessage.NormalizedError)"
        Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message $Result -Sev 'Error' -LogData $ErrorMessage
        $StatusCode = Get-CippErrorStatusCode -ErrorRecord $_
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = @{ Results = $Result }
        })
}
