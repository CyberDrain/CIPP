function Invoke-ExecDefenderDetectionRule {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        Security.Defender.ReadWrite
    .SYNOPSIS
        Switch Defender XDR custom detection rules on or off in one tenant
    .DESCRIPTION
        Switches up to 100 Microsoft Defender XDR custom detection rules on or off in one tenant by their ids, as listed by ListDefenderDetectionRules, and reports each one. Only the status of a rule is changed. Microsoft allows about 100 rule changes a minute.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $APIName = $Request.Params.CIPPEndpoint
    $Headers = $Request.Headers
    # One tenant: its default domain or tenant id.
    $TenantFilter = $Request.Body.tenantFilter
    # enabled switches the rules on, disabled switches them off.
    $Status = $Request.Body.Status

    if ($TenantFilter -isnot [string] -or [string]::IsNullOrWhiteSpace($TenantFilter) -or $TenantFilter -eq 'AllTenants') {
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = @{ Results = 'tenantFilter must name one tenant.' } })
    }
    if ($Status -isnot [string] -or $Status -cnotin 'enabled', 'disabled') {
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = @{ Results = 'Status must be enabled or disabled.' } })
    }
    $Rules = [System.Collections.Generic.List[object]]::new()
    $Seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    # The rules to change, up to 100: each with its id, and optionally its name for the results.
    foreach ($Rule in $Request.Body.Rules) {
        # The rule id as listed by ListDefenderDetectionRules
        if ($Rule.id -isnot [string] -or $Rule.id -notmatch '\A([0-9]{1,100}|[A-Za-z][A-Za-z0-9_-]{0,99})\z') {
            return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = @{ Results = 'Rules must be a list of custom detection rules, each with its id.' } })
        }
        if ($Seen.Add($Rule.id)) { $Rules.Add(@{ id = $Rule.id; name = "$($Rule.name)" }) }
    }
    if ($Rules.Count -eq 0 -or $Rules.Count -gt 100) {
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = @{ Results = 'Rules must hold between 1 and 100 rules.' } })
    }

    try {
        $Result = @(Set-CIPPDefenderDetectionRule -TenantFilter $TenantFilter -Rules $Rules -Status $Status -Headers $Headers -APIName $APIName)
        $StatusCode = Get-CippBulkStatusCode -Total $Result.Count -Failed $Result.Where({ $_.state -eq 'error' }).Count
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        $Result = "Failed to switch $($Status -eq 'enabled' ? 'on' : 'off') custom detections in $($TenantFilter): $($ErrorMessage.NormalizedError) Refresh the list to see which changed, then try again."
        Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message "$Result (rule ids $($Rules.id -join ', '))" -sev Error -LogData $ErrorMessage
        $StatusCode = Get-CippErrorStatusCode -ErrorRecord $_
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = @{ Results = $Result }
        })
}
