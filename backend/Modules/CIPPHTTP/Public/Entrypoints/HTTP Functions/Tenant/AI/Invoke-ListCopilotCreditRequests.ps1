function Invoke-ListCopilotCreditRequests {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        Tenant.AI.Read
    .SYNOPSIS
        Lists users' requests for Microsoft 365 Copilot credits
    .DESCRIPTION
        Lists users' requests for Copilot access or more credits, and whether each is pending, approved or
        rejected.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $TenantFilter = $Request.Query.tenantFilter
    # pending, approved or rejected; omit for every request
    $State = switch ($Request.Query.state) {
        'pending' { 'pending' }
        'approved' { 'approved' }
        'rejected' { 'rejected' }
    }

    try {
        $Filter = if ($State) { "&`$filter=state eq '$State'" }
        $Uri = "https://graph.microsoft.com/beta/copilot/costManagement/creditRequests?`$top=200$Filter"
        $Results = foreach ($Item in @(New-GraphGetRequest -uri $Uri -tenantid $TenantFilter)) {
            [PSCustomObject]@{
                id                 = $Item.id
                etag               = $Item.'@odata.etag'
                state              = $Item.state
                requestType        = switch ($Item.requestType) { 'firstTimeAccess' { 'First-time access' } 'additionalCredits' { 'More credits' } default { $Item.requestType } }
                serviceId          = $Item.serviceId
                requestedBy        = $Item.requestedBy.user.displayName ?? $Item.requestedBy.user.id
                requestedById      = $Item.requestedBy.user.id
                decisionBy         = $Item.decisionBy.user.displayName
                createdDateTime    = $Item.createdDateTime
                expirationDateTime = $Item.expirationDateTime
            }
        }
        $StatusCode = [HttpStatusCode]::OK
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        $Results = $ErrorMessage.NormalizedError
        $StatusCode = Get-CippErrorStatusCode -ErrorRecord $_
        Write-LogMessage -API 'CopilotCostManagement' -tenant $TenantFilter -message "Could not list Copilot credit requests. Error: $($ErrorMessage.NormalizedError)" -Sev 'Error' -LogData $ErrorMessage
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = @($Results)
        })
}
