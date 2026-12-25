function Invoke-ExecSetPriorityAccount {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        Exchange.Mailbox.ReadWrite
    .DESCRIPTION
        Marks one account as a Microsoft 365 priority account, or removes the mark.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $APIName = $Request.Params.CIPPEndpoint
    $Headers = $Request.Headers
    $TenantFilter = $Request.Body.tenantFilter
    # User principal name of the account.
    $UserPrincipalName = $Request.Body.ID

    if (-not $Request.Body.ID) {
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = @{ Results = 'ID is required' } })
    }
    if ($null -eq $Request.Body.PriorityAccount) {
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = @{ Results = 'PriorityAccount is required' } })
    }
    # true marks the account as a priority account, false removes the mark.
    $PriorityAccount = $Request.Body.PriorityAccount -eq $true

    try {
        $null = New-ExoRequest -tenantid $TenantFilter -cmdlet 'Set-User' -cmdParams @{ Identity = $UserPrincipalName; VIP = $PriorityAccount }
        $Results = $PriorityAccount ? "Marked $UserPrincipalName as a priority account" : "Removed the priority account mark from $UserPrincipalName"
        Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message $Results -sev Info
        $StatusCode = [HttpStatusCode]::OK
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        $Results = "Could not change the priority account mark of $UserPrincipalName. Error: $($ErrorMessage.NormalizedError)"
        Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message $Results -sev Error -LogData $ErrorMessage
        $StatusCode = Get-CippErrorStatusCode -ErrorRecord $_
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = @{ Results = $Results }
        })
}
