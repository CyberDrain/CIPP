function Invoke-ListCopilotUserBalance {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        Tenant.AI.Read
    .SYNOPSIS
        Lists a user's Microsoft 365 Copilot credit balance per service
    .DESCRIPTION
        Returns a user's Copilot credits per service: limits, used and remaining, and whether they can use
        the service and why not.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $TenantFilter = $Request.Query.tenantFilter
    # Object id or userPrincipalName of the user to look up
    $UserId = $Request.Query.userId.value ?? $Request.Query.userId

    if (-not $UserId) {
        return ([HttpResponseContext]@{
                StatusCode = [HttpStatusCode]::BadRequest
                Body       = @{ Results = 'userId is required' }
            })
    }

    try {
        $Balance = New-GraphGetRequest -uri "https://graph.microsoft.com/beta/copilot/costManagement/userBalances/$([uri]::EscapeDataString($UserId))?`$expand=serviceBalances" -tenantid $TenantFilter -AsApp $true
        $Results = foreach ($Row in @($Balance.serviceBalances)) {
            $Limits = foreach ($Quantity in $Row.configuredPeriodLimit, $Row.configuredPerUserLimit, $Row.remainingQuantity) {
                if ($Quantity.'@odata.type' -match 'unlimited') { 'Unlimited' } else { $Quantity.value }
            }
            [PSCustomObject]@{
                serviceId            = $Row.serviceId
                spendingPolicyId     = $Row.spendingPolicyId
                isConsumptionAllowed = $Row.isConsumptionAllowed
                accessDecisionReason = switch ($Row.accessDecisionReason) { 'allowed' { 'Allowed' } 'notEntitled' { 'No Copilot licence or policy for this service' } 'limitExhausted' { 'Credit limit used up' } default { $Row.accessDecisionReason } }
                consumedQuantity     = $Row.consumedQuantity
                remainingQuantity    = $Limits[2]
                periodLimit          = $Limits[0]
                perUserLimit         = $Limits[1]
                unit                 = $Row.unit
                lastUpdated          = $Row.dataStatus.lastModifiedDateTime
            }
        }
        $StatusCode = [HttpStatusCode]::OK
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        $Results = $ErrorMessage.NormalizedError
        $StatusCode = Get-CippErrorStatusCode -ErrorRecord $_
        Write-LogMessage -API 'CopilotCostManagement' -tenant $TenantFilter -message "Could not read the Copilot balance for $UserId. Error: $($ErrorMessage.NormalizedError)" -Sev 'Error' -LogData $ErrorMessage
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = @($Results)
        })
}
