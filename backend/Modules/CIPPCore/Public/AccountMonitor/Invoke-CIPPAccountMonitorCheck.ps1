function Invoke-CIPPAccountMonitorCheck {
    <#
    .SYNOPSIS
        Runs the Account Monitoring rules over new activity for one tenant and returns the hit rows it wrote.
    .DESCRIPTION
        Hits are written first, then the recent sign-ins, then the baseline, so a repeated run cannot lose a hit.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding(SupportsShouldProcess = $true)]
    param(
        [Parameter(Mandatory = $true)][string]$TenantFilter,
        [Parameter(Mandatory = $true)][string]$CustomerId,
        $Records,
        $Settings
    )

    $Rules = Get-CIPPAccountMonitorRules
    if (-not $script:AccountMonitorHeuristics) { $script:AccountMonitorHeuristics = Get-CIPPBecHeuristics }
    $Now = [datetimeoffset]::UtcNow.ToUnixTimeSeconds()
    $Hits = [System.Collections.Generic.List[object]]::new()

    $Disabled = @(if ($Settings.DisabledRules) { $Settings.DisabledRules | ConvertFrom-Json })

    # the tenant's own domains, kept for an hour per tenant: read on every poll otherwise
    if (-not $script:AccountMonitorDomains) { $script:AccountMonitorDomains = @{} }
    $Known = $script:AccountMonitorDomains[$CustomerId]
    if (-not $Known -or $Known.Expires -lt $Now) {
        $DomainTable = Get-CIPPTable -TableName 'Domains'
        $Known = @{ Expires = $Now + 3600; Domains = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase) }
        foreach ($Domain in Get-CIPPAzDataTableEntity @DomainTable -Filter "PartitionKey eq 'TenantDomains' and TenantGUID eq '$CustomerId'" -Property PartitionKey, RowKey) { $null = $Known.Domains.Add([string]$Domain.RowKey) }
        $script:AccountMonitorDomains[$CustomerId] = $Known
    }
    $InternalDomains = $Known.Domains

    # guests, GDAP technicians and other accounts from outside the tenant are not this tenant's to flag.
    # Without a domain list for the tenant only guests can be told apart.
    $Records = @(foreach ($Record in $Records) {
            $Actor = [string]$Record.UserId
            if ($Actor -like '*#EXT#*') { continue }
            if ($InternalDomains.Count -gt 0 -and $Actor -match '@(?<Domain>[^@\s]+)$' -and -not $InternalDomains.Contains($Matches.Domain) -and $Matches.Domain -ne $TenantFilter) { continue }
            $Record
        })

    foreach ($Hit in Get-CIPPAccountMonitorEventHit -Records $Records -Rules $Rules -Heuristics $script:AccountMonitorHeuristics -RogueApps (Get-CIPPBecRogueAppFeed)) {
        if ($Hit.Rule -in $Disabled) { continue }
        if ($Hit.Rule -eq 'ExternalForwarding' -and ($InternalDomains.Contains([string]$Hit.Details.Domain) -or $Hit.Details.Domain -eq $TenantFilter)) { continue }
        $Hits.Add($Hit)
    }

    $SignIns = [System.Collections.Generic.List[object]]::new()
    $Addresses = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    $UserIds = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    foreach ($Record in $Records) {
        if ($Record.Operation -notin 'UserLoggedIn', 'UserLoginFailed') { continue }
        $IP = [string](ConvertTo-CIPPBecHostAddress -Address ([string]$Record.ClientIP))
        if (-not $IP) { continue }
        $Success = $Record.Operation -eq 'UserLoggedIn'
        # a failed sign-in for a name that does not exist has no object id, and still counts towards a spray
        if ($Success -and $Record.UserKey -notmatch '^[0-9a-fA-F-]{36}$') { continue }
        $SessionId = ''
        $OS = ''
        $Browser = ''
        foreach ($Property in $Record.DeviceProperties) {
            if ($Property.Name -eq 'SessionId') { $SessionId = [string]$Property.Value } elseif ($Property.Name -eq 'OS') { $OS = [string]$Property.Value } elseif ($Property.Name -eq 'BrowserType') { $Browser = [string]$Property.Value }
        }
        $DeviceCode = $false
        $UserAgent = ''
        foreach ($Property in $Record.ExtendedProperties) {
            if ($Property.Name -eq 'RequestType') { $DeviceCode = $Property.Value -eq 'Cmsi:Cmsi' } elseif ($Property.Name -eq 'UserAgent') { $UserAgent = [string]$Property.Value }
        }
        $SignIns.Add([pscustomobject]@{
                Id                = [string]$Record.Id
                # the feed writes UTC without a zone
                Time              = ([datetimeoffset][datetime]::SpecifyKind([datetime]$Record.CreationTime, 'Utc')).ToUnixTimeSeconds()
                UserId            = ([string]$Record.UserKey).ToLowerInvariant()
                UserPrincipalName = [string]$Record.UserId
                IP                = $IP
                Success           = $Success
                SessionId         = $SessionId
                DeviceCode        = $DeviceCode
                Client            = if ($Success) { Get-CIPPAccountMonitorClient -OS $OS -Browser $Browser -UserAgent $UserAgent }
            })
        $null = $Addresses.Add($IP)
        if ($Success) { $null = $UserIds.Add(([string]$Record.UserKey).ToLowerInvariant()) }
    }

    if ($SignIns.Count -gt 0) {
        $SignIns.Sort([System.Comparison[object]] { param($A, $B) $A.Time.CompareTo($B.Time) })
        $Geo = Get-CIPPGeoIPLocationBatch -IPs @($Addresses)
        $BaselineTable = Get-CIPPTable -TableName 'AccountMonitorBaseline'
        $SignInTable = Get-CIPPTable -TableName 'AccountMonitorSignIns'
        $KeepFrom = $Now - [int]$Rules.recentSignIns.keepHours * 3600

        $Rows = @{}
        $Baselines = @{}
        $Recent = @{}
        foreach ($UserId in $UserIds) {
            $Row = Get-CIPPAzDataTableEntity @BaselineTable -Filter "PartitionKey eq '$CustomerId' and RowKey eq '$UserId'"
            if ($Row) {
                $Rows[$UserId] = $Row
                $Data = $Row.Data | ConvertFrom-Json -AsHashtable
                $Total = 0
                foreach ($Entry in $Data.IPs.PSBase.Values) { $Total += [int]$Entry.SignIns }
                $Baselines[$UserId] = @{ Data = $Data; Learning = ([datetimeoffset]$Row.LearningUntil).ToUnixTimeSeconds() -gt $Now -and $Total -lt [int]$Rules.baseline.minSignIns }
            }
            $Recent[$UserId] = [System.Collections.Generic.List[object]]::new()
            $Stored = Get-CIPPAzDataTableEntity @SignInTable -Filter "PartitionKey eq '$CustomerId' and RowKey eq '$UserId'"
            if ($Stored.Data) {
                foreach ($Entry in @($Stored.Data | ConvertFrom-Json -AsHashtable)) { if ($Entry.T -ge $KeepFrom) { $Recent[$UserId].Add($Entry) } }
            }
        }

        # some Entra sign-ins say "Not Available" in place of the name; detections are kept per name
        $Names = @{}
        foreach ($SignIn in $SignIns) { if ($SignIn.UserPrincipalName.Contains('@')) { $Names[$SignIn.UserId] = $SignIn.UserPrincipalName } }
        foreach ($SignIn in $SignIns) {
            if ($SignIn.UserPrincipalName.Contains('@')) { continue }
            $StoredName = [string]$Rows[$SignIn.UserId].UserPrincipalName
            $SignIn.UserPrincipalName = if ($Names[$SignIn.UserId]) { $Names[$SignIn.UserId] } elseif ($StoredName.Contains('@')) { $StoredName } else { $SignIn.UserId }
        }

        $Spray = @{}
        $SprayRow = Get-CIPPAzDataTableEntity @SignInTable -Filter "PartitionKey eq '$CustomerId' and RowKey eq 'FailedSignIns'"
        if ($SprayRow.Data) {
            $StoredSpray = $SprayRow.Data | ConvertFrom-Json -AsHashtable
            foreach ($Address in $StoredSpray.PSBase.Keys) {
                $Spray[$Address] = @{ Users = [System.Collections.Generic.List[string]]::new([string[]]@($StoredSpray[$Address].Users)); Last = $StoredSpray[$Address].Last }
            }
        }

        $ClientRow = Get-CIPPAzDataTableEntity @SignInTable -Filter "PartitionKey eq '$CustomerId' and RowKey eq 'Clients'"
        $Clients = @{ Known = if ($ClientRow.Data) { $ClientRow.Data | ConvertFrom-Json -AsHashtable } else { @{} } }
        $Clients.Learning = -not $ClientRow.LearningUntil -or ([datetimeoffset]$ClientRow.LearningUntil).ToUnixTimeSeconds() -gt $Now
        $ClientCount = $Clients.Known.PSBase.Count

        $BadAddresses = @{}
        foreach ($SignIn in $SignIns) {
            if (-not $SignIn.Success -or $BadAddresses.ContainsKey($SignIn.IP)) { continue }
            $BadAddresses[$SignIn.IP] = Find-CIPPMaliciousHost -Address $SignIn.IP -Lists @($Rules.badAddressLists)
        }

        $Trips = @{}
        foreach ($Hit in Get-CIPPAccountMonitorSignInHit -SignIns $SignIns -Geo $Geo -Baselines $Baselines -Recent $Recent -Spray $Spray -Clients $Clients -BadAddresses $BadAddresses -Rules $Rules) {
            if ($Hit.Rule -in $Disabled) { continue }
            if ($Hit.Rule -in 'NewCountryAndNetwork', 'ImpossibleTravel') {
                if (-not $Trips.ContainsKey($Hit.UserId)) { $Trips[$Hit.UserId] = @((Get-CIPPBecTravelWindows -TenantFilter $TenantFilter -UserId $Hit.UserId -UserPrincipalName $Hit.UserPrincipalName).Data) }
                if (Find-CIPPBecApprovedTravel -TravelWindows $Trips[$Hit.UserId] -Country $Hit.Details.Country -When ([datetimeoffset]::FromUnixTimeSeconds($Hit.EventTime).UtcDateTime)) { continue }
            }
            $Hits.Add($Hit)
        }
    }

    if ($Hits.Count -gt 0) {
        $HitTable = Get-CIPPTable -TableName 'AccountMonitorHits'
        $Entities = foreach ($Hit in $Hits) {
            @{
                PartitionKey      = $CustomerId
                RowKey            = '{0:D10}_{1}_{2}' -f [long]$Hit.EventTime, $Hit.EventId, $Hit.Rule
                Rule              = $Hit.Rule
                UserPrincipalName = $Hit.UserPrincipalName
                UserId            = [string]$Hit.UserId
                EventTime         = [long]$Hit.EventTime
                Weight            = [int]$Rules.weights.($Hit.Rule)
                Learning          = $Hit.Learning -eq $true
                Details           = [string](ConvertTo-Json -InputObject $Hit.Details -Compress -Depth 3)
            }
        }
        if ($PSCmdlet.ShouldProcess($TenantFilter, 'Record Account Monitoring hits')) {
            $null = Add-CIPPAzDataTableEntity @HitTable -Entity @($Entities) -Force
        }
        $Entities
    }

    if ($SignIns.Count -gt 0 -and $PSCmdlet.ShouldProcess($TenantFilter, 'Update Account Monitoring sign-in history')) {
        $Max = [int]$Rules.recentSignIns.maxPerUser
        $Entities = @(
            foreach ($UserId in $Recent.PSBase.Keys) {
                $List = $Recent[$UserId]
                if ($List.Count -gt $Max) { $List.RemoveRange(0, $List.Count - $Max) }
                @{ PartitionKey = $CustomerId; RowKey = $UserId; Data = [string](ConvertTo-Json -InputObject @($List) -Compress -Depth 3) }
            }
            $Kept = @{}
            $SprayFrom = $Now - [int]$Rules.spray.windowMinutes * 60
            foreach ($Address in $Spray.PSBase.Keys) {
                if ($Spray[$Address].Last -ge $SprayFrom -and $Kept.Count -lt [int]$Rules.spray.maxAddresses) { $Kept[$Address] = @{ Users = @($Spray[$Address].Users); Last = $Spray[$Address].Last } }
            }
            @{ PartitionKey = $CustomerId; RowKey = 'FailedSignIns'; Data = [string](ConvertTo-Json -InputObject $Kept -Compress -Depth 3) }
            if ($Clients.Known.PSBase.Count -ne $ClientCount) {
                @{
                    PartitionKey  = $CustomerId
                    RowKey        = 'Clients'
                    LearningUntil = if ($ClientRow.LearningUntil) { [string]$ClientRow.LearningUntil } else { [datetime]::UtcNow.AddDays([int]$Rules.clients.learningDays).ToString('o') }
                    Data          = [string](ConvertTo-Json -InputObject $Clients.Known -Compress -Depth 3)
                }
            }
        )
        $null = Add-CIPPAzDataTableEntity @SignInTable -Entity $Entities -Force
        Set-CIPPAccountMonitorBaseline -CustomerId $CustomerId -SignIns $SignIns -Rows $Rows -Geo $Geo -Config $Rules.baseline
    }
}
