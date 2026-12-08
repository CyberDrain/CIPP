Function Invoke-RemoveSensitivityLabelPolicy {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        Security.SensitivityLabel.ReadWrite
    .DESCRIPTION
        Deletes a sensitivity label policy, matched by its exact name. Users lose the policy's labels in their apps within 24 hours; labels already on content stay.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $APIName = $Request.Params.CIPPEndpoint
    $Headers = $Request.Headers
    $TenantFilter = $Request.Query.tenantFilter ?? $Request.Body.tenantFilter
    # The exact name of the label policy to delete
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
        $Result = "Could not read the label policies of $TenantFilter, so nothing was deleted: $($ErrorMessage.NormalizedError)"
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
        $null = New-ExoRequest -tenantid $TenantFilter -cmdlet 'Remove-LabelPolicy' -cmdParams @{ Identity = $Policy.Guid } -Compliance -useSystemMailbox $true -ErrorAction Stop
        $Result = "Deleted label policy '$Name'. Users lose its labels in their apps within 24 hours."
        Write-LogMessage -Headers $Headers -API $APIName -tenant $TenantFilter -message $Result -Sev Info
        $StatusCode = [HttpStatusCode]::OK
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        $Result = "Failed to delete label policy '$Name': $($ErrorMessage.NormalizedError)"
        Write-LogMessage -Headers $Headers -API $APIName -tenant $TenantFilter -message $Result -Sev Error -LogData $ErrorMessage
        $StatusCode = [HttpStatusCode]::InternalServerError
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = @{ Results = $Result }
        })
}
