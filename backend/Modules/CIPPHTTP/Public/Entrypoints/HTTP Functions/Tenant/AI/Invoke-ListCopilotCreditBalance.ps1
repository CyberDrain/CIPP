function Invoke-ListCopilotCreditBalance {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        Tenant.AI.Read
    .SYNOPSIS
        Lists the tenant's Microsoft 365 Copilot credit balance
    .DESCRIPTION
        Returns the tenant's Copilot credits purchased, used and remaining, per billing method.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $TenantFilter = $Request.Query.tenantFilter

    try {
        $Balance = New-GraphGetRequest -uri 'https://graph.microsoft.com/beta/copilot/costManagement/getTenantCreditBalance' -tenantid $TenantFilter -AsApp $true
        $Results = foreach ($Row in @($Balance.billingMethodBalances)) {
            [PSCustomObject]@{
                billingMethod     = $Row.billingMethod
                purchasedQuantity = $Row.purchasedQuantity
                consumedQuantity  = $Row.consumedQuantity
                remainingQuantity = $Row.remainingQuantity
                unit              = $Row.unit
                lastUpdated       = $Row.dataStatus.lastModifiedDateTime
            }
        }
        $StatusCode = [HttpStatusCode]::OK
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        $Results = $ErrorMessage.NormalizedError
        $StatusCode = Get-CippErrorStatusCode -ErrorRecord $_
        Write-LogMessage -API 'CopilotCostManagement' -tenant $TenantFilter -message "Could not read the Copilot credit balance. Error: $($ErrorMessage.NormalizedError)" -Sev 'Error' -LogData $ErrorMessage
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = @($Results)
        })
}
