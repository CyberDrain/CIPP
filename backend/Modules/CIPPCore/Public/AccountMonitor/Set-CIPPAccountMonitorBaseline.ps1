function Set-CIPPAccountMonitorBaseline {
    <#
    .SYNOPSIS
        Adds successful sign-ins to each user's Account Monitoring baseline: IPs, networks and countries seen.
    .DESCRIPTION
        A new user is learning until LearningUntil, or at once when the tenant's sign-in log history could be read.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding(SupportsShouldProcess = $true)]
    param(
        [Parameter(Mandatory = $true)][string]$TenantFilter,
        [Parameter(Mandatory = $true)][string]$CustomerId,
        $SignIns,
        [hashtable]$Rows = @{},
        [hashtable]$Geo = @{},
        [Parameter(Mandatory = $true)]$Config
    )

    $ByUser = @{}
    foreach ($SignIn in $SignIns) {
        if (-not $SignIn.Success) { continue }
        $UserId = [string]$SignIn.UserId
        if (-not $ByUser[$UserId]) { $ByUser[$UserId] = [System.Collections.Generic.List[object[]]]::new() }
        $ByUser[$UserId].Add(@([string]$SignIn.IP, $SignIn.Time))
    }
    if ($ByUser.Count -eq 0) { return }

    $Table = Get-CIPPTable -TableName 'AccountMonitorBaseline'
    $Now = [datetime]::UtcNow
    $Expired = ([datetimeoffset]$Now.AddDays(-[int]$Config.retainDays)).ToUnixTimeSeconds()
    $HasSignInLog = $null
    $Backfills = 0

    $Entities = foreach ($UserId in $ByUser.Keys) {
        $Row = $Rows[$UserId]
        $Data = if ($Row.Data) { $Row.Data | ConvertFrom-Json -AsHashtable } else { @{ IPs = @{}; ASNs = @{}; Countries = @{} } }
        $Entity = @{
            PartitionKey  = $CustomerId
            RowKey        = $UserId
            Created       = if ($Row.Created) { [string]$Row.Created } else { $Now.ToString('o') }
            LearningUntil = if ($Row.LearningUntil) { [string]$Row.LearningUntil } else { $Now.AddDays([int]$Config.learningDays).ToString('o') }
            Backfilled    = $Row.Backfilled -eq $true
        }

        # each item: map, key, first seen, last seen, sign-ins
        $Seen = [System.Collections.Generic.List[object[]]]::new()
        foreach ($SignIn in $ByUser[$UserId]) {
            $Place = $Geo[$SignIn[0]]
            $Seen.Add(@('IPs', $SignIn[0], $SignIn[1], $SignIn[1], 1))
            if ([string]$Place.AS -match '^AS(\d+)') { $Seen.Add(@('ASNs', $Matches[1], $SignIn[1], $SignIn[1], 1)) }
            if ($Place.CountryOrRegion) { $Seen.Add(@('Countries', [string]$Place.CountryOrRegion, $SignIn[1], $SignIn[1], 1)) }
        }

        if (-not $Entity.Backfilled -and $Backfills -lt [int]$Config.backfillsPerPoll) {
            if ($null -eq $HasSignInLog) {
                $Plans = Get-CIPPTenantCapabilities -TenantFilter $TenantFilter
                $HasSignInLog = $Plans.AAD_PREMIUM -eq $true -or $Plans.AAD_PREMIUM_P2 -eq $true
            }
            if ($HasSignInLog) {
                $Backfills++
                $History = Get-CIPPBecSignInBaseline -TenantFilter $TenantFilter -UserId $UserId -StartDate $Now.AddDays(-[int]$Config.backfillDays) -EndDate $Now
                if (-not $History.Error) {
                    foreach ($Known in $History.Data.IPs) {
                        if (-not $Known.FirstSeen) { continue }
                        $First = ([datetimeoffset]$Known.FirstSeen).ToUnixTimeSeconds()
                        $Last = ([datetimeoffset]$Known.LastSeen).ToUnixTimeSeconds()
                        $Seen.Add(@('IPs', [string]$Known.IP, $First, $Last, [int]$Known.SignIns))
                        if ($Known.ASN) { $Seen.Add(@('ASNs', [string]$Known.ASN, $First, $Last, [int]$Known.SignIns)) }
                        if ($Known.Country) { $Seen.Add(@('Countries', [string]$Known.Country, $First, $Last, [int]$Known.SignIns)) }
                    }
                    $Entity.Backfilled = $true
                    $Entity.LearningUntil = $Now.ToString('o')
                }
            }
        }

        foreach ($Item in $Seen) {
            $Map = $Data[$Item[0]]
            $Entry = $Map[$Item[1]]
            if (-not $Entry) {
                $Map[$Item[1]] = @{ FirstSeen = $Item[2]; LastSeen = $Item[3]; SignIns = $Item[4] }
                continue
            }
            if ($Item[2] -lt $Entry.FirstSeen) { $Entry.FirstSeen = $Item[2] }
            if ($Item[3] -gt $Entry.LastSeen) { $Entry.LastSeen = $Item[3] }
            $Entry.SignIns = [int]$Entry.SignIns + $Item[4]
        }
        foreach ($Map in $Data['IPs'], $Data['ASNs'], $Data['Countries']) {
            foreach ($Key in @($Map.PSBase.Keys)) {
                if ($Map[$Key].LastSeen -lt $Expired) { $Map.Remove($Key) }
            }
        }

        $Entity.Data = [CIPP.CippJson]::ToJson($Data, 5) ?? [string](ConvertTo-Json -InputObject $Data -Depth 5 -Compress)
        $Entity
    }

    if ($PSCmdlet.ShouldProcess($TenantFilter, 'Update the Account Monitoring baseline')) {
        $null = Add-CIPPAzDataTableEntity @Table -Entity @($Entities) -Force
    }
}
