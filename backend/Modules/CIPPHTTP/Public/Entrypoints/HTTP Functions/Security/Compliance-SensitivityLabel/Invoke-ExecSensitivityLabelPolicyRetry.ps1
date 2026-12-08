Function Invoke-ExecSensitivityLabelPolicyRetry {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        Security.SensitivityLabel.ReadWrite
    .DESCRIPTION
        Asks Microsoft to distribute a sensitivity label policy to users again, matched by its exact name. Use it only when distribution failed.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $APIName = $Request.Params.CIPPEndpoint
    $Headers = $Request.Headers
    $TenantFilter = $Request.Query.tenantFilter ?? $Request.Body.tenantFilter
    # The exact name of the label policy to distribute again
    $Name = $Request.Query.Name ?? $Request.Body.Name

    if (-not $Name) {
        return ([HttpResponseContext]@{
                StatusCode = [HttpStatusCode]::BadRequest
                Body       = @{ Results = 'Name is required' }
            })
    }

    try {
        $Policies = New-ExoRequest -tenantid $TenantFilter -cmdlet 'Get-LabelPolicy' -Compliance -ErrorAction Stop
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        $Result = "Could not read the label policies of $TenantFilter, so distribution was not retried: $($ErrorMessage.NormalizedError)"
        Write-LogMessage -Headers $Headers -API $APIName -tenant $TenantFilter -message $Result -Sev Error -LogData $ErrorMessage
        return ([HttpResponseContext]@{
                StatusCode = [HttpStatusCode]::InternalServerError
                Body       = @{ Results = $Result }
            })
    }

    $Policy = $null
    foreach ($Candidate in $Policies) {
        if ($Candidate.Name -ceq $Name) { $Policy = $Candidate; break }
    }
    if (-not $Policy) {
        return ([HttpResponseContext]@{
                StatusCode = [HttpStatusCode]::NotFound
                Body       = @{ Results = "No label policy named '$Name' exists in $TenantFilter." }
            })
    }

    try {
        $null = New-ExoRequest -tenantid $TenantFilter -cmdlet 'Set-LabelPolicy' -cmdParams @{ Identity = $Policy.Guid; RetryDistribution = $true } -Compliance -useSystemMailbox $true -ErrorAction Stop
        $Result = "Asked Microsoft to distribute label policy '$Name' again. It can take up to 24 hours to reach users."
        Write-LogMessage -Headers $Headers -API $APIName -tenant $TenantFilter -message $Result -Sev Info
        $StatusCode = [HttpStatusCode]::OK
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        $Result = "Failed to retry distribution of label policy '$Name': $($ErrorMessage.NormalizedError)"
        Write-LogMessage -Headers $Headers -API $APIName -tenant $TenantFilter -message $Result -Sev Error -LogData $ErrorMessage
        $StatusCode = [HttpStatusCode]::InternalServerError
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = @{ Results = $Result }
        })
}
