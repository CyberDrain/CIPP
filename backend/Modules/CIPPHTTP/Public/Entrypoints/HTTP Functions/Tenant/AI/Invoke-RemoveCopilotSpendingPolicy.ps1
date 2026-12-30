function Invoke-RemoveCopilotSpendingPolicy {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        Tenant.AI.ReadWrite
    .SYNOPSIS
        Deletes a Microsoft 365 Copilot spending policy
    .DESCRIPTION
        Deletes a Copilot spending policy. Policies cannot be disabled.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)
    $APIName = $Request.Params.CIPPEndpoint
    $Headers = $Request.Headers
    $TenantFilter = $Request.Body.tenantFilter
    # Id of the spending policy to delete
    $PolicyId = $Request.Body.id
    $Name = $Request.Body.displayName ?? $PolicyId

    if (-not $PolicyId) {
        return ([HttpResponseContext]@{
                StatusCode = [HttpStatusCode]::BadRequest
                Body       = @{ Results = 'id is required' }
            })
    }

    try {
        $Uri = "https://graph.microsoft.com/beta/copilot/costManagement/spendingPolicies/$PolicyId"
        # Graph exposes the policy ETag only on its service settings.
        $Etag = @((New-GraphGetRequest -uri "$Uri/serviceSettings" -tenantid $TenantFilter -AsApp $true).parentEtag)[0]
        $null = New-GraphPOSTRequest -uri $Uri -tenantid $TenantFilter -type DELETE -AddedHeaders @{ 'If-Match' = $Etag }
        $Result = "Deleted spending policy '$Name'"
        Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message $Result -Sev 'Info'
        $StatusCode = [HttpStatusCode]::OK
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        $Result = "Failed to delete spending policy '$Name': $($ErrorMessage.NormalizedError)"
        $StatusCode = Get-CippErrorStatusCode -ErrorRecord $_
        Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message $Result -Sev $(if ($StatusCode -lt 500) { 'Warning' } else { 'Error' }) -LogData $ErrorMessage
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = @{ Results = $Result }
        })
}
