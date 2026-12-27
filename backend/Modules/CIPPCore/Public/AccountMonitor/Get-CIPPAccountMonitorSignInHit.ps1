function Get-CIPPAccountMonitorSignInHit {
    <#
    .SYNOPSIS
        Checks sign-ins against the Account Monitoring rules that compare a sign-in with what came before.
    .DESCRIPTION
        Reads and writes no storage: the caller loads the state and saves what this adds to -Recent, -Spray and -Clients.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        $SignIns,
        [hashtable]$Geo = @{},
        [hashtable]$Baselines = @{},
        [hashtable]$Recent = @{},
        [hashtable]$Spray = @{},
        [hashtable]$Clients = @{ Known = @{} },
        [hashtable]$BadAddresses = @{},
        [Parameter(Mandatory = $true)]$Rules
    )

    $Difference = @{ ip = 1; asn = 2; country = 3 }
    $MinDifference = [int]$Difference[[string]$Rules.sessionReuse.minDifference]
    $SprayWindow = [int]$Rules.spray.windowMinutes * 60
    $MinSprayUsers = [int]$Rules.spray.minUsers

    # an office address sees failures from many users all day: only an address no account used before counts as a spray
    $UsedSince = @{}
    foreach ($Baseline in $Baselines.PSBase.Values) {
        foreach ($Address in $Baseline.Data.IPs.PSBase.Keys) {
            $First = [long]$Baseline.Data.IPs[$Address].FirstSeen
            if ($First -gt 0 -and (-not $UsedSince[$Address] -or $First -lt $UsedSince[$Address])) { $UsedSince[$Address] = $First }
        }
    }

    foreach ($SignIn in $SignIns) {
        $IP = [string]$SignIn.IP
        $Place = $Geo[$IP]
        $Asn = if ([string]$Place.AS -match '^AS(\d+)') { $Matches[1] } else { '' }
        $Country = [string]$Place.CountryOrRegion

        if (-not $SignIn.Success) {
            $Attempts = $Spray[$IP]
            if (-not $Attempts -or $Attempts.Last -lt $SignIn.Time - $SprayWindow) { $Attempts = @{ Users = [System.Collections.Generic.List[string]]::new(); Last = 0 }; $Spray[$IP] = $Attempts }
            if ($Attempts.Users.Count -le $MinSprayUsers -and -not $Attempts.Users.Contains([string]$SignIn.UserPrincipalName)) { $Attempts.Users.Add([string]$SignIn.UserPrincipalName) }
            $Attempts.Last = $SignIn.Time
            continue
        }

        $UserId = [string]$SignIn.UserId
        $Known = $Baselines[$UserId]
        if (-not $Known) { $Known = @{ Learning = $true; Data = @{ IPs = @{}; ASNs = @{}; Countries = @{} } }; $Baselines[$UserId] = $Known }
        # places seen earlier in this batch: kept beside the stored baseline, which is saved as read plus what is learned
        if (-not $Known.Batch) { $Known.Batch = @{ IPs = [System.Collections.Generic.HashSet[string]]::new(); ASNs = [System.Collections.Generic.HashSet[string]]::new(); Countries = [System.Collections.Generic.HashSet[string]]::new() } }
        if (-not $Recent[$UserId]) { $Recent[$UserId] = [System.Collections.Generic.List[object]]::new() }
        $History = $Recent[$UserId]
        $NewIP = -not $Known.Data.IPs.ContainsKey($IP) -and -not $Known.Batch.IPs.Contains($IP)
        $NewAsn = $Asn -and -not $Known.Data.ASNs.ContainsKey($Asn) -and -not $Known.Batch.ASNs.Contains($Asn)
        $NewCountry = $Country -and -not $Known.Data.Countries.ContainsKey($Country) -and -not $Known.Batch.Countries.Contains($Country)
        $Found = [System.Collections.Generic.List[object[]]]::new()

        $Reason = if ($BadAddresses[$IP]) { "On the $($BadAddresses[$IP]) block list" } elseif ([string]$Place.Proxy -eq 'True') { 'Proxy or VPN' } elseif ([string]$Place.Hosting -eq 'True') { 'Hosting provider' }

        # people move one session between home, office and mobile data all day: only a network new to the account counts,
        # and only when it is in another country or is a proxy, hosting or blocked network
        if ($SignIn.SessionId -and $(if ($MinDifference -le 1) { $NewIP } else { $NewAsn -or $NewCountry })) {
            foreach ($Prior in $History) {
                if ($Prior.S -ne $SignIn.SessionId -or $Prior.IP -eq $IP) { continue }
                $Level = if ($Country -and $Prior.C -and $Prior.C -ne $Country) { 'country' } elseif ($Asn -and $Prior.A -and $Prior.A -ne $Asn) { 'asn' } else { 'ip' }
                if ($Difference[$Level] -ge $MinDifference -and ($Level -eq 'country' -or $Reason)) {
                    $Found.Add(@('SessionReuse', $false, @{ OtherIP = $Prior.IP; OtherCountry = $Prior.C; OtherASN = $Prior.A; Differs = $Level }))
                    break
                }
            }
        }

        $Attempts = $Spray[$IP]
        if ($Attempts -and -not $Attempts.Known -and $Attempts.Last -ge $SignIn.Time - $SprayWindow -and -not ($UsedSince[$IP] -and $UsedSince[$IP] -lt $SignIn.Time - $SprayWindow)) {
            $Others = $Attempts.Users.Count - [int]$Attempts.Users.Contains([string]$SignIn.UserPrincipalName)
            if ($Others -ge $MinSprayUsers) { $Found.Add(@('SprayThenSuccess', $false, @{ FailedUsers = $Others })) }
        }

        if ($NewIP) {
            # relay and VPN services hand out a new address every time: a proxy network the account already uses is not new
            if ($Reason -and ($BadAddresses[$IP] -or $NewAsn -or -not $Asn)) { $Found.Add(@('RiskyAddress', $false, @{ Reason = $Reason })) }

            $Last = if ($History.Count -gt 0) { $History[$History.Count - 1] }
            # inside one country the distance is mostly a mobile network placed in the wrong city
            if ($Last -and $null -ne $Last.La -and $null -ne $Place.Lat -and $Last.IP -ne $IP -and $Last.C -and $Country -and $Last.C -ne $Country) {
                $Lat1 = [double]$Last.La * [math]::PI / 180
                $Lat2 = [double]$Place.Lat * [math]::PI / 180
                $DeltaLat = $Lat2 - $Lat1
                $DeltaLon = ([double]$Place.Lon - [double]$Last.Lo) * [math]::PI / 180
                $A = [math]::Pow([math]::Sin($DeltaLat / 2), 2) + [math]::Cos($Lat1) * [math]::Cos($Lat2) * [math]::Pow([math]::Sin($DeltaLon / 2), 2)
                # 1.0, not 1: with an integer PowerShell rounds the other argument to a whole number
                $Kilometers = 6371 * 2 * [math]::Asin([math]::Min(1.0, [math]::Sqrt($A)))
                $Hours = [math]::Max(($SignIn.Time - $Last.T) / 3600, 1 / 60)
                if ($Kilometers -ge [double]$Rules.impossibleTravel.minKilometers -and $Kilometers / $Hours -gt [double]$Rules.impossibleTravel.maxKilometersPerHour) {
                    $Found.Add(@('ImpossibleTravel', $false, @{ FromIP = $Last.IP; FromCountry = $Last.C; Kilometers = [int]$Kilometers; Minutes = [int]($Hours * 60) }))
                }
            }
        }
        if ($NewCountry -and $NewAsn) { $Found.Add(@('NewCountryAndNetwork', ($Known.Learning -eq $true), @{})) }
        if ($SignIn.DeviceCode -and $NewAsn) { $Found.Add(@('DeviceCodeNewNetwork', ($Known.Learning -eq $true), @{})) }
        if ($SignIn.Client -and -not $Clients.Known.ContainsKey([string]$SignIn.Client) -and $Clients.Known.PSBase.Count -lt [int]$Rules.clients.maxClients) {
            $Found.Add(@('NewClient', ($Clients.Learning -eq $true), @{ Client = [string]$SignIn.Client }))
            $Clients.Known[[string]$SignIn.Client] = $SignIn.Time
        }

        foreach ($Hit in $Found) {
            $Details = $Hit[2]
            $Details.IP = $IP
            $Details.Country = $Country
            $Details.ASN = $Asn
            [pscustomobject]@{
                Rule              = $Hit[0]
                UserId            = $UserId
                UserPrincipalName = ([string]$SignIn.UserPrincipalName).ToLowerInvariant()
                EventId           = [string]$SignIn.Id
                EventTime         = $SignIn.Time
                Learning          = $Hit[1]
                Details           = $Details
            }
        }

        # later sign-ins in this batch from the same place are no longer new
        $null = $Known.Batch.IPs.Add($IP)
        if ($Asn) { $null = $Known.Batch.ASNs.Add($Asn) }
        if ($Country) { $null = $Known.Batch.Countries.Add($Country) }
        # one entry per session and address, kept in sign-in order: the last entry is always the latest sign-in
        $Session = [string]$SignIn.SessionId
        for ($I = $History.Count - 1; $I -ge 0; $I--) {
            if ($History[$I].S -eq $Session -and $History[$I].IP -eq $IP) { $History.RemoveAt($I); break }
        }
        $History.Add(@{ T = $SignIn.Time; IP = $IP; A = $Asn; C = $Country; La = $Place.Lat; Lo = $Place.Lon; S = $Session })
    }
}
