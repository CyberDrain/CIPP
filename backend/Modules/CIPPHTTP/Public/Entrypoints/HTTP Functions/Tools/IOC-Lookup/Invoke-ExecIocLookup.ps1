function Invoke-ExecIocLookup {
    <#
    .FUNCTIONALITY
        Entrypoint,AnyTenant
    .ROLE
        Identity.User.ReadWrite
    .SYNOPSIS
        Starts, repeats or deletes an IOC lookup: a search of tenants' sign-in and audit logs for indicators of compromise.
    .DESCRIPTION
        POST with Action=Start searches the sign-in log and the audit log of the chosen tenants for the indicators given: IP addresses, IPv4 ranges, user agents, application ids, app names and user names. One search runs per tenant in the background and the matches are kept with the lookup. POST with Action=Rerun and the Id of an earlier lookup searches again as a new lookup. POST with Action=Delete removes a lookup and its matches.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $APIName = $Request.Params.CIPPEndpoint
    $Headers = $Request.Headers
    $StatusCode = [HttpStatusCode]::OK
    $Start = $null

    try {
        $Table = Get-CIPPTable -TableName 'IocLookups'
        $ResultTable = Get-CIPPTable -TableName 'IocLookupResults'
        # Start, Rerun (search again with an earlier lookup's indicators and tenants) or Delete
        $Action = [string]$Request.Body.Action
        if ($Action -eq 'Delete') {
            # The lookup to delete
            $Id = [string]$Request.Body.Id
            if ($Id -notmatch '^[0-9a-fA-F-]{36}$') {
                $StatusCode = [HttpStatusCode]::BadRequest
                throw 'Id is required'
            }
            $Lookup = Get-CIPPAzDataTableEntity @Table -Filter "PartitionKey eq 'Lookup' and RowKey eq '$Id'"
            if (-not $Lookup) {
                $StatusCode = [HttpStatusCode]::NotFound
                throw 'This lookup no longer exists'
            }
            $Rows = @(Get-CIPPAzDataTableEntity @ResultTable -Filter "PartitionKey eq '$Id'" -Property PartitionKey, RowKey)
            if ($Rows.Count -gt 0) { $null = Remove-CIPPAzDataTableEntity @ResultTable -Entity $Rows -Force }
            $null = Remove-CIPPAzDataTableEntity @Table -Entity $Lookup -Force
            $Results = "Deleted the IOC lookup '$($Lookup.Name)' and its matches"
            Write-LogMessage -headers $Headers -API $APIName -tenant 'Global' -message $Results -Sev 'Info'
        } elseif ($Action -eq 'Rerun') {
            # The earlier lookup to search again, with the same indicators, tenants and number of days
            $Id = [string]$Request.Body.Id
            if ($Id -notmatch '^[0-9a-fA-F-]{36}$') {
                $StatusCode = [HttpStatusCode]::BadRequest
                throw 'Id is required'
            }
            $Earlier = Get-CIPPAzDataTableEntity @Table -Filter "PartitionKey eq 'Lookup' and RowKey eq '$Id'"
            if (-not $Earlier) {
                $StatusCode = [HttpStatusCode]::NotFound
                throw 'This lookup no longer exists'
            }
            $Searched = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
            foreach ($Row in Get-CIPPAzDataTableEntity @ResultTable -Filter "PartitionKey eq '$Id' and RowKey ge 'T|' and RowKey lt 'T|~'" -Property PartitionKey, RowKey, Tenant) { $null = $Searched.Add([string]$Row.Tenant) }
            $Start = @{
                Name       = [string]$Earlier.Name
                Days       = [int]$Earlier.Days
                Indicators = @(foreach ($Indicator in @([string]$Earlier.Indicators | ConvertFrom-Json)) { @{ Type = [string]$Indicator.Type; Value = [string]$Indicator.Value } })
                # Get-Tenants only returns the tenants the caller may see
                Tenants    = @(foreach ($Tenant in Get-Tenants) { if ($Searched.Contains([string]$Tenant.customerId)) { $Tenant } })
                Refused    = @()
            }
            if ($Start.Tenants.Count -eq 0) {
                $StatusCode = [HttpStatusCode]::BadRequest
                throw 'None of the tenants of this lookup can be searched any more'
            }
        } elseif ($Action -eq 'Start') {
            # The indicators to search for: IP addresses, IPv4 ranges such as 102.206.48.0/22, user agents, application ids, app names written as 'AppName: Foxit' and the start of user names written as 'UserName: zz'
            $Entered = @(foreach ($Entry in $Request.Body.Indicators) { [string]($Entry.value ?? $Entry) })
            $Indicators = [System.Collections.Generic.List[object]]::new()
            $Refused = [System.Collections.Generic.List[string]]::new()
            $Seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
            foreach ($Entry in $Entered) {
                # vendors publish addresses written so they cannot be clicked: 192.34.22[.]4
                # and advisories are pasted with bullets, a label in front ("IP: ") and bold, code or quote marks
                $Wrapping = '^[\s`*_"''<>]+|[\s`*_"''<>,;.]+$'
                $Value = $Entry -replace $Wrapping -replace '^(?:[-*+\u2022\u00B7\u25AA\u25E6\u2023\u2013\u2014]|\d+[.)])\s+' -replace '^(?:ip(?:v[46])?(?: address)?|range|cidr|user[- ]?agent|app(?:lication)?[- ]?id|client[- ]?id)\s*[:=]\s*' -replace $Wrapping
                $Value = $Value.Replace('[.]', '.').Replace('(.)', '.').Replace('[:]', ':')
                if (-not $Value) { continue }
                $Address = $null
                $Type = if ($Value -match '^app ?name\s*[:=]\s*(.*)$') {
                    $Value = $Matches[1].Trim()
                    if ($Value.Length -lt 2) { $Refused.Add("AppName: $Value (an app name needs at least 2 characters)"); continue }
                    'AppName'
                } elseif ($Value -match '^user ?name\s*[:=]\s*(.*)$') {
                    $Value = $Matches[1].Trim()
                    if ($Value.Length -lt 2) { $Refused.Add("UserName: $Value (a user name needs at least 2 characters)"); continue }
                    'UserName'
                } elseif ($Value -match '^(\d{1,3}\.){3}\d{1,3}/(\d{1,2})$') {
                    $Bits = [int]$Matches[2]
                    try {
                        if ($Bits -lt 16 -or $Bits -gt 32) { throw 'size' }
                        if ([System.Net.IPNetwork]::Parse($Value).ToString() -ne $Value) { throw 'start' }
                    } catch { $Refused.Add("$Value (a range must be IPv4, start on its first address and be /16 or smaller)"); continue }
                    'Range'
                } elseif (($Value.Contains('.') -or $Value.Contains(':')) -and [System.Net.IPAddress]::TryParse($Value, [ref]$Address)) {
                    $Value = $Address.ToString()
                    'IP'
                } elseif ($Value -match '^[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$') {
                    $Value = $Value.ToLowerInvariant()
                    'AppId'
                } elseif ($Value.Length -ge 4 -and $Value.Length -le 256) {
                    'UserAgent'
                } else { $Refused.Add("$Value (too short to search for)"); continue }
                if ($Seen.Add("$Type|$Value")) { $Indicators.Add(@{ Type = $Type; Value = $Value }) }
            }
            if ($Indicators.Count -eq 0) {
                $StatusCode = [HttpStatusCode]::BadRequest
                throw "Enter at least one indicator.$(if ($Refused.Count) { " Not usable: $($Refused -join '; ')" })"
            }
            if ($Indicators.Count -gt 500) {
                $StatusCode = [HttpStatusCode]::BadRequest
                throw "A lookup takes up to 500 indicators; this one has $($Indicators.Count). Split it into more lookups."
            }

            # How many days back to search, 1 to 30
            $Days = [int]($Request.Body.Days.value ?? $Request.Body.Days)
            if ($Days -lt 1 -or $Days -gt 30) { $Days = 7 }

            # The tenants to search: AllTenants, or tenants by default domain or customerId
            $Wanted = @(foreach ($Target in $Request.Body.Tenants) { $Name = [string]($Target.value ?? $Target); if ($Name) { $Name } })
            # Get-Tenants only returns the tenants the caller may see
            $Allowed = @(Get-Tenants)
            $Tenants = if ($Wanted -contains 'AllTenants') { $Allowed } else {
                $Lookup = Get-CIPPTenantLookup -Tenants $Allowed
                $Picked = @{}
                foreach ($Name in $Wanted) { $Tenant = $Lookup[$Name]; if ($Tenant) { $Picked[[string]$Tenant.customerId] = $Tenant } }
                @($Picked.Values)
            }
            if (@($Tenants).Count -eq 0) {
                $StatusCode = [HttpStatusCode]::BadRequest
                throw 'Choose All Tenants or at least one tenant'
            }

            # A name to recognise the lookup by, such as the vendor and date of the advisory
            $Name = ([string]$Request.Body.Name).Trim()
            $Start = @{ Name = $Name; Days = $Days; Indicators = @($Indicators); Tenants = @($Tenants); Refused = @($Refused) }
        } else {
            $StatusCode = [HttpStatusCode]::BadRequest
            throw 'Action must be Start, Rerun or Delete'
        }

        if ($Start) {
            $Id = [guid]::NewGuid().ToString()
            $Now = [datetime]::UtcNow
            $Name = $Start.Name; $Days = $Start.Days; $Indicators = $Start.Indicators; $Tenants = $Start.Tenants; $Refused = $Start.Refused
            if (-not $Name) { $Name = "IOC lookup $($Now.ToString('yyyy-MM-dd HH:mm')) UTC" }
            $RequestedBy = try { ([System.Text.Encoding]::UTF8.GetString([System.Convert]::FromBase64String($Headers.'x-ms-client-principal')) | ConvertFrom-Json).userDetails } catch { 'CIPP' }

            $null = Add-CIPPAzDataTableEntity @Table -Entity @{
                PartitionKey = 'Lookup'
                RowKey       = $Id
                Name         = $Name
                Indicators   = [string](ConvertTo-Json -InputObject @($Indicators) -Compress -Depth 3)
                Days         = $Days
                StartDate    = $Now.AddDays(-$Days).ToString('o')
                EndDate      = $Now.ToString('o')
                CreatedAt    = $Now.ToString('o')
                RequestedBy  = [string]$RequestedBy
                TenantCount  = @($Tenants).Count
            } -Force
            $null = Add-CIPPAzDataTableEntity @ResultTable -Entity @(foreach ($Tenant in $Tenants) {
                    @{ PartitionKey = $Id; RowKey = "T|$($Tenant.customerId)"; Tenant = [string]$Tenant.customerId; Status = 'Queued'; Matches = 0 }
                }) -Force
            $null = Start-CIPPOrchestrator -InputObject ([pscustomobject]@{
                    OrchestratorName = "IocLookup_$Id"
                    Batch            = @(foreach ($Tenant in $Tenants) { [pscustomobject]@{ FunctionName = 'IocLookupTenant'; LookupId = $Id; customerId = [string]$Tenant.customerId; TenantFilter = [string]$Tenant.defaultDomainName } })
                    SkipLog          = $true
                    Priority         = 3
                })
            $Results = "Started the IOC lookup '$Name': $($Indicators.Count) indicators in $(@($Tenants).Count) tenants over the last $Days days.$(if ($Refused.Count) { " Left out: $($Refused -join '; ')." })"
            Write-LogMessage -headers $Headers -API $APIName -tenant 'Global' -message $Results -Sev 'Info'
        }
    } catch {
        $Results = "The IOC lookup request failed: $($_.Exception.Message)"
        if ($StatusCode -eq [HttpStatusCode]::OK) {
            $StatusCode = [HttpStatusCode]::InternalServerError
            Write-LogMessage -headers $Headers -API $APIName -tenant 'Global' -message $Results -Sev 'Error' -LogData (Get-CippException -Exception $_)
        } else {
            Write-LogMessage -headers $Headers -API $APIName -tenant 'Global' -message $Results -Sev 'Warning'
        }
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = @{ Results = $Results }
        })
}
