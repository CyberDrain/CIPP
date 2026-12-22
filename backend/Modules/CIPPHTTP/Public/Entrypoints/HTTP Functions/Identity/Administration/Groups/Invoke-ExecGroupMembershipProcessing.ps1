function Invoke-ExecGroupMembershipProcessing {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        Identity.Group.ReadWrite
    .DESCRIPTION
        Pauses or resumes the membership rule of a dynamic group. While paused, the members stay as they are.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $APIName = $Request.Params.CIPPEndpoint
    $Headers = $Request.Headers
    $TenantFilter = $Request.Body.tenantFilter
    # Object id of the dynamic group.
    $ID = $Request.Body.ID
    # On or Paused: whether the membership rule is evaluated.
    $ProcessingState = $Request.Body.membershipRuleProcessingState
    $Name = $Request.Body.displayName ?? $ID

    if (-not $TenantFilter -or $TenantFilter -eq 'AllTenants') {
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = @{ Results = 'Error: tenantFilter is required and must be a single tenant' } })
    }
    if (-not $Request.Body.ID) {
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = @{ Results = 'Error: ID is required' } })
    }
    if (-not $Request.Body.membershipRuleProcessingState) {
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = @{ Results = 'Error: membershipRuleProcessingState is required' } })
    }
    if (-not (Test-IsGuid -String "$ID")) {
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = @{ Results = 'Error: ID must be the object id of a group' } })
    }
    if ($ProcessingState -notin 'On', 'Paused') {
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = @{ Results = "Error: Unsupported rule processing state '$ProcessingState'. Use On or Paused" } })
    }

    $Verb = if ($ProcessingState -eq 'Paused') { 'Paused' } else { 'Resumed' }
    try {
        $null = New-GraphPOSTRequest -uri "https://graph.microsoft.com/beta/groups/$ID" -tenantid $TenantFilter -type PATCH -body (ConvertTo-Json -InputObject @{ membershipRuleProcessingState = $ProcessingState } -Compress)
        $Result = "$Verb dynamic membership of group '$Name'"
        Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message $Result -Sev 'Info'
        $StatusCode = [HttpStatusCode]::OK
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        $Result = "Failed to set dynamic membership of group '$Name' to $($ProcessingState): $($ErrorMessage.NormalizedError)"
        Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message $Result -Sev 'Error' -LogData $ErrorMessage
        $StatusCode = Get-CippErrorStatusCode -ErrorRecord $_
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = @{ Results = $Result }
        })
}
