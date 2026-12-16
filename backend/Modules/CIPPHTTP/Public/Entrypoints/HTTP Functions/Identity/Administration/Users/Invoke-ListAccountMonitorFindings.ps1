function Invoke-ListAccountMonitorFindings {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        Identity.User.Read
    .SYNOPSIS
        Lists what Account Monitoring found for one flagged account.
    .DESCRIPTION
        Lists each finding behind one Account Monitoring detection: what was found, when, and the address, country and network it came from where the finding is a sign-in. Holds no message subjects, file names or rule names.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $TenantFilter = $Request.Query.tenantFilter
    # The flagged account
    $UserPrincipalName = [string]$Request.Query.userPrincipalName
    # The detection's Start value from ListAccountMonitorDetections
    $Start = $Request.Query.start -as [long]

    if (-not $UserPrincipalName -or -not $Start) {
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = @{ Results = 'userPrincipalName and start are required' } })
    }

    try {
        $Rules = [System.IO.File]::ReadAllText((Join-Path $env:CIPPRootPath 'Config\AccountMonitorRules.json')) | ConvertFrom-Json
        $Window = [int]$Rules.window.hours * 3600
        $Table = Get-CIPPTable -TableName 'AccountMonitorHits'
        $CustomerId = (Get-CIPPTenantPartitionKey -TenantFilter $TenantFilter).Primary
        $Filter = "PartitionKey eq '{0}' and RowKey gt '{1:D10}' and RowKey lt '{2:D10}'" -f ($CustomerId -replace "'", "''"), ($Start - $Window), ($Start + $Window)
        $Body = @(foreach ($Row in Get-CIPPAzDataTableEntity @Table -Filter $Filter) {
                if ($Row.UserPrincipalName -ne $UserPrincipalName -or [int]$Row.Weight -le 0) { continue }
                $Details = [string]$Row.Details | ConvertFrom-Json
                $Notes = @(
                    $Details.Reason
                    $Details.Reasons
                    if ($Details.OtherIP) { "Also used from $($Details.OtherIP) ($($Details.OtherCountry))" }
                    if ($Details.FailedUsers) { "$($Details.FailedUsers) other accounts failed to sign in from this address" }
                    if ($Details.Kilometers) { "$($Details.Kilometers) km from $($Details.FromIP) ($($Details.FromCountry)) in $($Details.Minutes) minutes" }
                    if ($Details.ForwardsTo) { "Forwards to $($Details.ForwardsTo)" }
                    if ($Details.AppName) { "App: $($Details.AppName)" }
                    if ($Details.Scopes) { "Permissions: $(@($Details.Scopes) -join ', ')" }
                    if ($Details.Role) { "Role: $($Details.Role), added: $($Details.AddedUser)" }
                    if ($Details.Actions) { "Rule actions: $(@($Details.Actions) -join ', ')" }
                )
                [pscustomobject]@{
                    Finding       = [string]$Rules.labels.($Row.Rule)
                    EventDateTime = [datetimeoffset]::FromUnixTimeSeconds([long]$Row.EventTime).UtcDateTime.ToString('o')
                    Address       = $Details.IP
                    Country       = $Details.Country
                    Network       = if ($Details.ASN) { "AS$($Details.ASN)" }
                    Details       = @($Notes).Where({ $_ }) -join '. '
                }
            })
        $StatusCode = [HttpStatusCode]::OK
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        $Body = @{ Results = "Failed to list the findings for $UserPrincipalName`: $($ErrorMessage.NormalizedError)" }
        $StatusCode = [HttpStatusCode]::InternalServerError
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = $Body
        })
}
