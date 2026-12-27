function Push-AccountMonitorLearn {
    <#
        .FUNCTIONALITY
        Entrypoint
        .SYNOPSIS
        Learns where every account in a tenant signed in from over the last 30 days.
        .DESCRIPTION
        Reads the Entra sign-in log where the tenant has Entra ID P1, otherwise the unified audit log, and
        writes one baseline row per account. Only successful interactive sign-ins are read.
    #>
    param($Item)

    $CustomerId = [string]$Item.customerId
    $TenantFilter = [string]$Item.TenantFilter
    $FeedTable = Get-CIPPTable -TableName 'AccountMonitorFeed'
    $Started = [datetime]::UtcNow

    try {
        $Rules = Get-CIPPAccountMonitorRules
        $From = $Started.AddDays(-[int]$Rules.baseline.historyDays)
        $ByUser = @{}
        $Names = @{}
        $Clients = @{}
        # each item: user id, address, time, network, country, user principal name, client, latitude, longitude
        $Fold = { process {
                if ($_[0] -notmatch '^[0-9a-fA-F-]{36}$') { return }
                $IP = [string](ConvertTo-CIPPBecHostAddress -Address ([string]$_[1]))
                if (-not $IP) { return }
                $UserId = ([string]$_[0]).ToLowerInvariant()
                if ($_[6] -and $Clients.Count -lt [int]$Rules.clients.maxClients -and (-not $Clients[$_[6]] -or $_[2] -lt $Clients[$_[6]])) { $Clients[$_[6]] = $_[2] }
                if (-not $ByUser[$UserId]) { $ByUser[$UserId] = @{} }
                if (-not $Names[$UserId] -and ([string]$_[5]).Contains('@')) { $Names[$UserId] = [string]$_[5] }
                $Seen = $ByUser[$UserId][$IP]
                if (-not $Seen) { $ByUser[$UserId][$IP] = @{ First = $_[2]; Last = $_[2]; SignIns = 1; ASN = [string]$_[3]; Country = [string]$_[4]; Lat = $_[7]; Lon = $_[8] }; return }
                if ($_[2] -lt $Seen.First) { $Seen.First = $_[2] }
                if ($_[2] -gt $Seen.Last) { $Seen.Last = $_[2] }
                $Seen.SignIns++
            } }

        $Plans = Get-CIPPTenantCapabilities -TenantFilter $TenantFilter
        if ($Plans.AAD_PREMIUM -eq $true -or $Plans.AAD_PREMIUM_P2 -eq $true) {
            Search-CIPPBecSignIn -TenantFilter $TenantFilter -Filter 'status/errorCode eq 0' -StartDate $From -EndDate $Started -Select 'createdDateTime,userId,userPrincipalName,ipAddress,autonomousSystemNumber,location,deviceDetail,userAgent' -Stream | & { process {
                    , @($_.userId, $_.ipAddress, ([datetimeoffset]$_.createdDateTime).ToUnixTimeSeconds(), $_.autonomousSystemNumber, $_.location.countryOrRegion, $_.userPrincipalName, (Get-CIPPAccountMonitorClient -OS $_.deviceDetail.operatingSystem -Browser $_.deviceDetail.browser -UserAgent $_.userAgent), $_.location.geoCoordinates.latitude, $_.location.geoCoordinates.longitude)
                } } | . $Fold
        } else {
            $Audit = Search-CIPPBecAuditLog -TenantFilter $TenantFilter -StartDate $From -EndDate $Started -Operations 'UserLoggedIn' -RecordType 'AzureActiveDirectoryStsLogon' -MaxPages 200
            $Audit.Records | & { process {
                    # the audit log writes UTC without a zone
                    $OS = ''
                    $Browser = ''
                    $UserAgent = ''
                    foreach ($Property in $_.AuditData.DeviceProperties) { if ($Property.Name -eq 'OS') { $OS = [string]$Property.Value } elseif ($Property.Name -eq 'BrowserType') { $Browser = [string]$Property.Value } }
                    foreach ($Property in $_.AuditData.ExtendedProperties) { if ($Property.Name -eq 'UserAgent') { $UserAgent = [string]$Property.Value; break } }
                    , @($_.AuditData.UserKey, $_.AuditData.ClientIP, ([datetimeoffset][datetime]::SpecifyKind([datetime]$_.AuditData.CreationTime, 'Utc')).ToUnixTimeSeconds(), '', '', $_.AuditData.UserId, (Get-CIPPAccountMonitorClient -OS $OS -Browser $Browser -UserAgent $UserAgent), $null, $null)
                } } | . $Fold
            $Addresses = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
            foreach ($Known in $ByUser.Values) { foreach ($IP in $Known.Keys) { $null = $Addresses.Add($IP) } }
            $Geo = Get-CIPPGeoIPLocationBatch -IPs @($Addresses)
            foreach ($Known in $ByUser.Values) {
                foreach ($IP in $Known.Keys) {
                    $Known[$IP].ASN = if ([string]$Geo[$IP].AS -match '^AS(\d+)') { $Matches[1] } else { '' }
                    $Known[$IP].Country = [string]$Geo[$IP].CountryOrRegion
                    $Known[$IP].Lat = $Geo[$IP].Lat
                    $Known[$IP].Lon = $Geo[$IP].Lon
                }
            }
        }

        $Table = Get-CIPPTable -TableName 'AccountMonitorBaseline'
        $Existing = @{}
        foreach ($Row in Get-CIPPAzDataTableEntity @Table -Filter "PartitionKey eq '$CustomerId'") { $Existing[[string]$Row.RowKey] = $Row }
        $Entities = [System.Collections.Generic.List[object]]::new()
        foreach ($UserId in $ByUser.Keys) {
            $Row = $Existing[$UserId]
            $Data = if ($Row.Data) { $Row.Data | ConvertFrom-Json -AsHashtable } else { @{ IPs = @{}; ASNs = @{}; Countries = @{} } }
            foreach ($IP in $ByUser[$UserId].Keys) {
                $Seen = $ByUser[$UserId][$IP]
                foreach ($Pair in @(@('IPs', $IP), @('ASNs', $Seen.ASN), @('Countries', $Seen.Country))) {
                    if (-not $Pair[1]) { continue }
                    $Entry = $Data[$Pair[0]][$Pair[1]]
                    if (-not $Entry) { $Data[$Pair[0]][$Pair[1]] = @{ FirstSeen = $Seen.First; LastSeen = $Seen.Last; SignIns = $Seen.SignIns }; continue }
                    if ($Seen.First -lt $Entry.FirstSeen) { $Entry.FirstSeen = $Seen.First }
                    if ($Seen.Last -gt $Entry.LastSeen) { $Entry.LastSeen = $Seen.Last }
                    $Entry.SignIns = [int]$Entry.SignIns + $Seen.SignIns
                }
                $Data['IPs'][$IP].Country = $Seen.Country
                $Data['IPs'][$IP].ASN = $Seen.ASN
                if ($null -ne $Seen.Lat -and $null -ne $Seen.Lon) {
                    $Data['IPs'][$IP].Lat = [double]$Seen.Lat
                    $Data['IPs'][$IP].Lon = [double]$Seen.Lon
                }
            }
            $Entities.Add(@{
                    PartitionKey  = $CustomerId
                    RowKey        = $UserId
                    UserPrincipalName = if ($Names[$UserId]) { $Names[$UserId] } else { [string]$Row.UserPrincipalName }
                    Created       = if ($Row.Created) { [string]$Row.Created } else { $Started.ToString('o') }
                    LearningUntil = $Started.ToString('o')
                    Data          = [CIPP.CippJson]::ToJson($Data, 5) ?? [string](ConvertTo-Json -InputObject $Data -Depth 5 -Compress)
                })
            if ($Entities.Count -ge 100) {
                $null = Add-CIPPAzDataTableEntity @Table -Entity @($Entities) -Force
                $Entities.Clear()
            }
        }
        if ($Entities.Count -gt 0) { $null = Add-CIPPAzDataTableEntity @Table -Entity @($Entities) -Force }

        $SignInTable = Get-CIPPTable -TableName 'AccountMonitorSignIns'
        $ClientRow = Get-CIPPAzDataTableEntity @SignInTable -Filter "PartitionKey eq '$CustomerId' and RowKey eq 'Clients'"
        if ($ClientRow.Data) {
            $Live = $ClientRow.Data | ConvertFrom-Json -AsHashtable
            foreach ($Client in $Live.PSBase.Keys) { if (-not $Clients[$Client]) { $Clients[$Client] = $Live[$Client] } }
        }
        $null = Add-CIPPAzDataTableEntity @SignInTable -Entity @{
            PartitionKey  = $CustomerId
            RowKey        = 'Clients'
            LearningUntil = if ($ClientRow.LearningUntil) { [string]$ClientRow.LearningUntil } else { $Started.AddDays([int]$Rules.clients.learningDays).ToString('o') }
            Data          = [string](ConvertTo-Json -InputObject $Clients -Compress -Depth 3)
        } -Force

        $null = Add-CIPPAzDataTableEntity @FeedTable -Entity @{ PartitionKey = $CustomerId; RowKey = 'Learning'; Status = 'Learned'; StartedAt = $Started.ToString('o'); CompletedAt = [datetime]::UtcNow.ToString('o'); Accounts = $ByUser.Count } -Force
        Write-LogMessage -API 'AccountMonitor' -tenant $TenantFilter -message "Account Monitoring learned the sign-in history of $($ByUser.Count) accounts" -sev Info
    } catch {
        $null = Add-CIPPAzDataTableEntity @FeedTable -Entity @{ PartitionKey = $CustomerId; RowKey = 'Learning'; Status = 'Failed'; StartedAt = $Started.ToString('o'); Error = [string]$_.Exception.Message } -Force
        Write-LogMessage -API 'AccountMonitor' -tenant $TenantFilter -message "Account Monitoring could not learn the sign-in history of this tenant. CIPP tries again in an hour. $($_.Exception.Message)" -sev Warning -LogData (Get-CippException -Exception $_)
    }
}
