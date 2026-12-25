function Invoke-ExecBreachSearch {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        CIPP.BreachLookup.Read
    .DESCRIPTION
        Queues a breach search for a tenant against Have I Been Pwned. The search runs as a background job and can take up to 24 hours; this returns as soon as it is queued, not with the results. Read the results with ListBreachesTenant.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)
    $Headers = $Request.Headers
    # A single tenant; a breach search cannot run for All Tenants
    $TenantFilter = $Request.body.tenantFilter

    if (-not $TenantFilter -or $TenantFilter -eq 'AllTenants') {
        return ([HttpResponseContext]@{
                StatusCode = [HttpStatusCode]::BadRequest
                Body       = @{ Results = 'Select a single tenant to run a breach check.' }
            })
    }

    try {
        $null = New-BreachTenantSearch -TenantFilter $TenantFilter
        $Result = "Executing Search for $TenantFilter. This may take up to 24 hours to complete."
        Write-LogMessage -headers $Headers -API 'ExecBreachSearch' -tenant $TenantFilter -message 'Ran a breach search' -Sev 'Info'
        $StatusCode = [HttpStatusCode]::OK
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        $Result = "Failed to run the breach search: $($ErrorMessage.NormalizedError)"
        Write-LogMessage -headers $Headers -API 'ExecBreachSearch' -tenant $TenantFilter -message $Result -Sev 'Error' -LogData $ErrorMessage
        $StatusCode = Get-CippErrorStatusCode -ErrorRecord $_
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = @{ Results = $Result }
        })
}
