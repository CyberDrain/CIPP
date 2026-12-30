function Invoke-ListCopilotSpendingPolicies {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        Tenant.AI.Read
    .SYNOPSIS
        Lists Microsoft 365 Copilot spending policies
    .DESCRIPTION
        Lists a tenant's Copilot spending policies: credit limits, governed services, assigned groups and
        alerts.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $TenantFilter = $Request.Query.tenantFilter

    try {
        $Results = @(Get-CIPPCopilotSpendingPolicy -TenantFilter $TenantFilter)
        $StatusCode = [HttpStatusCode]::OK
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        $Results = $ErrorMessage.NormalizedError
        $StatusCode = Get-CippErrorStatusCode -ErrorRecord $_
        Write-LogMessage -API 'CopilotCostManagement' -tenant $TenantFilter -message "Could not list Copilot spending policies. Error: $($ErrorMessage.NormalizedError)" -Sev 'Error' -LogData $ErrorMessage
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = @($Results)
        })
}
