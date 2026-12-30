function Invoke-ExecCopilotCreditRequest {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        Tenant.AI.ReadWrite
    .SYNOPSIS
        Approves or rejects users' requests for Microsoft 365 Copilot credits
    .DESCRIPTION
        Approves or rejects pending Copilot credit requests. The user's spending policy still sets their
        limit.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)
    $APIName = $Request.Params.CIPPEndpoint
    $Headers = $Request.Headers
    $TenantFilter = $Request.Body.tenantFilter
    # approved or rejected
    $State = switch ($Request.Body.state.value ?? $Request.Body.state) {
        'approved' { 'approved' }
        'rejected' { 'rejected' }
    }
    # The requests to decide, each with the id and etag from ListCopilotCreditRequests
    $Items = @(foreach ($Item in @($Request.Body.requests)) { if ($Item.id) { $Item } })

    if (-not $State -or $Items.Count -eq 0) {
        return ([HttpResponseContext]@{
                StatusCode = [HttpStatusCode]::BadRequest
                Body       = @{ Results = 'state (approved or rejected) and at least one request are required' }
            })
    }

    $Verb = if ($State -eq 'approved') { 'Approved' } else { 'Rejected' }
    $Failed = 0
    try {
        $Results = for ($i = 0; $i -lt $Items.Count; $i += 100) {
            $Chunk = $Items[$i..([Math]::Min($i + 99, $Items.Count - 1))]
            $Body = @{ requests = @(foreach ($Item in $Chunk) { @{ requestId = $Item.id; state = $State; etag = $Item.etag } }) }
            $Response = New-GraphPOSTRequest -uri 'https://graph.microsoft.com/beta/copilot/costManagement/creditRequests/batchRecordDecisions' -tenantid $TenantFilter -type POST -body ([CIPP.CippJson]::ToJson($Body, 5) ?? (ConvertTo-Json -InputObject $Body -Depth 5 -Compress))
            foreach ($Item in @($Response.responses)) {
                if ($Item.status -eq 'succeeded') {
                    @{ resultText = "$Verb credit request $($Item.requestId)"; state = 'success' }
                } else {
                    $Failed++
                    $Reason = switch ($Item.status) {
                        'notFound' { 'it no longer exists' }
                        'preconditionFailed' { 'it changed since the list was loaded; refresh and try again' }
                        'invalidStateTransition' { 'it has already been decided' }
                        default { $Item.message ?? $Item.status }
                    }
                    @{ resultText = "Could not record a decision on credit request $($Item.requestId): $Reason"; state = 'error' }
                }
            }
        }
        $Results = @($Results)
        Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message "$Verb $($Results.Count - $Failed) of $($Items.Count) Copilot credit requests" -Sev $(if ($Failed) { 'Error' } else { 'Info' })
        $StatusCode = Get-CippBulkStatusCode -Total $Items.Count -Failed $Failed
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        $Results = "Failed to record decisions on Copilot credit requests: $($ErrorMessage.NormalizedError)"
        $StatusCode = Get-CippErrorStatusCode -ErrorRecord $_
        Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message $Results -Sev $(if ($StatusCode -lt 500) { 'Warning' } else { 'Error' }) -LogData $ErrorMessage
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = @{ Results = $Results }
        })
}
