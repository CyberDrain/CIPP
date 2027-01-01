function Invoke-ListIocLookups {
    <#
    .FUNCTIONALITY
        Entrypoint,AnyTenant
    .ROLE
        Identity.User.Read
    .SYNOPSIS
        Lists IOC lookups, or the matches and per-tenant progress of one lookup.
    .DESCRIPTION
        Without Id it lists every IOC lookup with its indicators, period, progress and number of matches. With Id it lists what was found: sign-ins, activity, apps installed and changes by or to those apps, each with tenant, time, account or app, address, operation and result. With Id and View=Tenants it lists each searched tenant with its status, what was found in one sentence, which checks were done and anything that could not be searched. Only tenants the caller may see are included.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    # The lookup to list matches or tenants for
    $Id = [string]$Request.Query.Id

    try {
        $Table = Get-CIPPTable -TableName 'IocLookups'
        $ResultTable = Get-CIPPTable -TableName 'IocLookupResults'
        # Get-Tenants only returns the tenants the caller may see
        $Tenants = @{}
        foreach ($Tenant in Get-Tenants -IncludeErrors) { $Tenants[[string]$Tenant.customerId] = [string]$Tenant.defaultDomainName }

        if (-not $Id) {
            $Body = @(foreach ($Lookup in Get-CIPPAzDataTableEntity @Table -Filter "PartitionKey eq 'Lookup'") {
                    $Done = 0; $Failed = 0; $Total = 0; $Found = 0; $Affected = 0
                    foreach ($Row in Get-CIPPAzDataTableEntity @ResultTable -Filter "PartitionKey eq '$($Lookup.RowKey)' and RowKey ge 'T|' and RowKey lt 'T|~'" -Property PartitionKey, RowKey, Tenant, Status, Matches) {
                        if (-not $Tenants.ContainsKey([string]$Row.Tenant)) { continue }
                        $Total++
                        $Found += [int]$Row.Matches
                        if ([int]$Row.Matches -gt 0) { $Affected++ }
                        if ($Row.Status -eq 'Done') { $Done++ } elseif ($Row.Status -eq 'Failed') { $Failed++ }
                    }
                    $Indicators = @([string]$Lookup.Indicators | ConvertFrom-Json)
                    $Searching = $Done + $Failed -lt $Total
                    $Summary = Get-CippIocIndicatorSummary -Indicators $Indicators
                    $Outcome = if ($Affected -eq 1) { 'Found in 1 tenant' } elseif ($Affected -gt 1) { "Found in $Affected tenants" } elseif ($Searching) { 'Nothing found so far' } else { 'Nothing found' }
                    [pscustomobject]@{
                        Id              = [string]$Lookup.RowKey
                        Name            = [string]$Lookup.Name
                        Status          = if ($Total -eq 0) { 'No tenants' } elseif ($Done + $Failed -lt $Total) { "Searching, $($Done + $Failed) of $Total tenants done" } elseif ($Failed -gt 0) { "Finished, $Failed of $Total tenants failed" } else { 'Finished' }
                        Outcome         = $Outcome
                        TenantsAffected = $Affected
                        Matches         = $Found
                        TenantsSearched = $Total
                        IndicatorCount  = $Indicators.Count
                        LookedFor       = $Summary
                        Indicators      = @($Indicators.Value)
                        IndicatorDetails = @($Indicators)
                        Days            = [int]$Lookup.Days
                        SearchStartDate = [string]$Lookup.StartDate
                        SearchEndDate   = [string]$Lookup.EndDate
                        StartedDateTime = [string]$Lookup.CreatedAt
                        RequestedBy     = [string]$Lookup.RequestedBy
                    }
                })
        } elseif ($Id -notmatch '^[0-9a-fA-F-]{36}$') {
            return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = @{ Results = 'Id is not a lookup id' } })
        } elseif ($Request.Query.View -eq 'Tenants') {
            $Body = @(foreach ($Row in Get-CIPPAzDataTableEntity @ResultTable -Filter "PartitionKey eq '$Id' and RowKey ge 'T|' and RowKey lt 'T|~'") {
                    if (-not $Tenants.ContainsKey([string]$Row.Tenant)) { continue }
                    [pscustomobject]@{
                        Tenant           = $Tenants[[string]$Row.Tenant]
                        Status           = [string]$Row.Status
                        Level            = [string]$Row.Level
                        Finding          = [string]$Row.Finding
                        Matches          = [int]$Row.Matches
                        AccountsReached  = [int]$Row.AccountsReached
                        AccountsTried    = [int]$Row.AccountsTried
                        AppsInstalled    = [int]$Row.AppsInstalled
                        Checks           = @(if ($Row.Checks) { [string]$Row.Checks | ConvertFrom-Json })
                        Notes            = [string]$Row.Notes
                        FinishedDateTime = [string]$Row.FinishedAt
                    }
                })
        } else {
            $Body = @(foreach ($Row in Get-CIPPAzDataTableEntity @ResultTable -Filter "PartitionKey eq '$Id' and RowKey ge 'M|' and RowKey lt 'M|~'") {
                    if (-not $Tenants.ContainsKey([string]$Row.Tenant)) { continue }
                    [pscustomobject]@{
                        Tenant      = $Tenants[[string]$Row.Tenant]
                        EventDateTime = [string]$Row.Time
                        Indicator   = [string]$Row.Indicator
                        Source      = [string]$Row.Source
                        Account     = [string]$Row.Account
                        Address     = [string]$Row.Address
                        Country     = [string]$Row.Country
                        Application = [string]$Row.Application
                        Operation   = [string]$Row.Operation
                        Result      = [string]$Row.Result
                        Detail      = [string]$Row.Detail
                        AppId       = [string]$Row.AppId
                        ServicePrincipalId = [string]$Row.ServicePrincipalId
                        UserAgent   = [string]$Row.UserAgent
                    }
                })
        }
        $StatusCode = [HttpStatusCode]::OK
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        $Body = @{ Results = "Failed to list IOC lookups: $($ErrorMessage.NormalizedError)" }
        $StatusCode = [HttpStatusCode]::InternalServerError
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = $Body
        })
}
