function Invoke-ListAccountMonitorSignInMap {
    <#
    .FUNCTIONALITY
        Entrypoint,AnyTenant
    .ROLE
        Identity.User.Read
    .SYNOPSIS
        Lists the places monitored accounts are known to sign in from, for a map.
    .DESCRIPTION
        Lists one row per place for one tenant, or for every tenant with tenantFilter=AllTenants: the coordinates, the country, how many sign-ins Account Monitoring has seen from there, and which accounts signed in from there, each with its addresses and number of sign-ins. These are the locations learned for each account, kept for 90 days after the last sign-in. Places come from the address of each sign-in and are approximate.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $TenantFilter = $Request.Query.tenantFilter ?? 'AllTenants'

    try {
        $Table = Get-CIPPTable -TableName 'AccountMonitorBaseline'
        $Rows = if ($TenantFilter -eq 'AllTenants') {
            # Get-Tenants only returns the tenants the caller may see, so All Tenants stays within their scope
            $Tenants = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
            foreach ($Tenant in Get-Tenants -IncludeErrors) { $null = $Tenants.Add([string]$Tenant.customerId) }
            foreach ($Row in Get-CIPPAzDataTableEntity @Table -Property PartitionKey, RowKey, UserPrincipalName, Data) { if ($Tenants.Contains([string]$Row.PartitionKey)) { $Row } }
        } else {
            $CustomerId = (Get-CIPPTenantPartitionKey -TenantFilter $TenantFilter).Primary
            Get-CIPPAzDataTableEntity @Table -Filter "PartitionKey eq '$($CustomerId -replace "'", "''")'" -Property PartitionKey, RowKey, UserPrincipalName, Data
        }

        # addresses learned before coordinates were stored are looked up here, from the location cache where it has them
        $Accounts = [System.Collections.Generic.List[object]]::new()
        $Missing = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
        foreach ($Row in $Rows) {
            $Known = if ($Row.Data) { ([string]$Row.Data | ConvertFrom-Json -AsHashtable).IPs }
            if ($null -eq $Known) { continue }
            $Accounts.Add(@{ Row = $Row; Known = $Known })
            foreach ($IP in $Known.PSBase.Keys) { if ($null -eq $Known[$IP].Lat -or $null -eq $Known[$IP].Lon) { $null = $Missing.Add([string]$IP) } }
        }
        $Geo = if ($Missing.Count -gt 0) { Get-CIPPGeoIPLocationBatch -IPs @($Missing) } else { @{} }

        $Places = @{}
        foreach ($Account in $Accounts) {
            $Row = $Account.Row
            foreach ($IP in $Account.Known.PSBase.Keys) {
                $Address = $Account.Known[$IP]
                $Lat = $Address.Lat ?? $Geo[[string]$IP].Lat
                $Lon = $Address.Lon ?? $Geo[[string]$IP].Lon
                if ($null -eq $Lat -or $null -eq $Lon) { continue }
                $Latitude = [math]::Round([double]$Lat, 1)
                $Longitude = [math]::Round([double]$Lon, 1)
                $Key = "$Latitude|$Longitude"
                if (-not $Places[$Key]) { $Places[$Key] = @{ Latitude = $Latitude; Longitude = $Longitude; Country = [string]$Address.Country; SignIns = 0; Accounts = @{} } }
                $Places[$Key].SignIns += [int]$Address.SignIns
                $AccountKey = "$($Row.PartitionKey)|$($Row.RowKey)"
                if (-not $Places[$Key].Accounts[$AccountKey]) {
                    $Places[$Key].Accounts[$AccountKey] = @{ Name = if ($Row.UserPrincipalName) { [string]$Row.UserPrincipalName } else { [string]$Row.RowKey }; SignIns = 0; Addresses = [System.Collections.Generic.List[string]]::new() }
                }
                $Places[$Key].Accounts[$AccountKey].SignIns += [int]$Address.SignIns
                $Places[$Key].Accounts[$AccountKey].Addresses.Add([string]$IP)
            }
        }
        $Body = @(foreach ($Place in $Places.PSBase.Values) {
                [pscustomobject]@{
                    Latitude  = $Place.Latitude
                    Longitude = $Place.Longitude
                    Country   = $Place.Country
                    SignIns   = $Place.SignIns
                    Accounts  = $Place.Accounts.PSBase.Count
                    Users     = @(foreach ($Account in $Place.Accounts.PSBase.Values) { [pscustomobject]@{ UserPrincipalName = $Account.Name; SignIns = $Account.SignIns; Addresses = @($Account.Addresses) } })
                }
            })
        $StatusCode = [HttpStatusCode]::OK
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        $Body = @{ Results = "Failed to list where accounts signed in from: $($ErrorMessage.NormalizedError)" }
        $StatusCode = [HttpStatusCode]::InternalServerError
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = $Body
        })
}
