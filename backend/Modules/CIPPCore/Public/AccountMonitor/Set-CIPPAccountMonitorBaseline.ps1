function Set-CIPPAccountMonitorBaseline {
    <#
    .SYNOPSIS
        Adds successful sign-ins to each user's Account Monitoring baseline (IPs, networks and countries seen) and stores their recent sign-ins.
    .DESCRIPTION
        An account first seen here is learning until LearningUntil; Push-AccountMonitorLearn fills in the history.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding(SupportsShouldProcess = $true)]
    param(
        [Parameter(Mandatory = $true)][string]$CustomerId,
        # successful sign-ins whose places are learned
        $SignIns,
        [hashtable]$Rows = @{},
        # each account's Data as parsed from its row; an account missing here starts empty
        [hashtable]$Baselines = @{},
        # each account's recent sign-ins, stored on its row so one read serves both
        [hashtable]$Recent = @{},
        [hashtable]$Names = @{},
        [hashtable]$Geo = @{},
        [Parameter(Mandatory = $true)]$Config
    )

    $ByUser = @{}
    foreach ($SignIn in $SignIns) {
        if (-not $SignIn.Success) { continue }
        $UserId = [string]$SignIn.UserId
        if (-not $ByUser[$UserId]) { $ByUser[$UserId] = [System.Collections.Generic.List[object[]]]::new() }
        $ByUser[$UserId].Add(@([string]$SignIn.IP, $SignIn.Time))
        if (-not $Names[$UserId]) { $Names[$UserId] = [string]$SignIn.UserPrincipalName }
    }
    $Users = [System.Collections.Generic.HashSet[string]]::new([string[]]@($ByUser.PSBase.Keys), [System.StringComparer]::Ordinal)
    $Users.UnionWith([string[]]@($Recent.PSBase.Keys))
    if ($Users.Count -eq 0) { return }

    $Table = Get-CIPPTable -TableName 'AccountMonitorBaseline'
    $Now = [datetime]::UtcNow
    $Expired = ([datetimeoffset]$Now.AddDays(-[int]$Config.retainDays)).ToUnixTimeSeconds()

    $Entities = foreach ($UserId in $Users) {
        $Row = $Rows[$UserId]
        $Data = $Baselines[$UserId].Data
        if (-not $Data) { $Data = if ($Row.Data) { $Row.Data | ConvertFrom-Json -AsHashtable } else { @{ IPs = @{}; ASNs = @{}; Countries = @{} } } }
        $Entity = @{
            PartitionKey      = $CustomerId
            RowKey            = $UserId
            UserPrincipalName = if ($Names[$UserId]) { $Names[$UserId] } else { [string]$Row.UserPrincipalName }
            Created           = if ($Row.Created) { [string]$Row.Created } else { $Now.ToString('o') }
            LearningUntil     = if ($Row.LearningUntil) { [string]$Row.LearningUntil } else { $Now.AddDays([int]$Config.learningDays).ToString('o') }
        }

        # each item: map, key, first seen, last seen, sign-ins
        $Seen = [System.Collections.Generic.List[object[]]]::new()
        foreach ($SignIn in $ByUser[$UserId]) {
            $Place = $Geo[$SignIn[0]]
            $Seen.Add(@('IPs', $SignIn[0], $SignIn[1], $SignIn[1], 1))
            if ([string]$Place.AS -match '^AS(\d+)') { $Seen.Add(@('ASNs', $Matches[1], $SignIn[1], $SignIn[1], 1)) }
            if ($Place.CountryOrRegion) { $Seen.Add(@('Countries', [string]$Place.CountryOrRegion, $SignIn[1], $SignIn[1], 1)) }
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
        foreach ($SignIn in $ByUser[$UserId]) {
            $Place = $Geo[$SignIn[0]]
            if (-not $Place) { continue }
            $Data['IPs'][$SignIn[0]].Country = [string]$Place.CountryOrRegion
            $Data['IPs'][$SignIn[0]].ASN = if ([string]$Place.AS -match '^AS(\d+)') { $Matches[1] } else { '' }
            if ($null -ne $Place.Lat -and $null -ne $Place.Lon) {
                $Data['IPs'][$SignIn[0]].Lat = [double]$Place.Lat
                $Data['IPs'][$SignIn[0]].Lon = [double]$Place.Lon
            }
        }
        foreach ($Map in $Data['IPs'], $Data['ASNs'], $Data['Countries']) {
            foreach ($Key in @($Map.PSBase.Keys)) {
                if ($Map[$Key].LastSeen -lt $Expired) { $Map.Remove($Key) }
            }
        }

        $Entity.Data = [CIPP.CippJson]::ToJson($Data, 5) ?? [string](ConvertTo-Json -InputObject $Data -Depth 5 -Compress)
        if ($Recent.ContainsKey($UserId)) {
            $List = @($Recent[$UserId])
            $Entity.Recent = [CIPP.CippJson]::ToJson($List, 3) ?? [string](ConvertTo-Json -InputObject $List -Depth 3 -Compress)
        } elseif ($Row.Recent) {
            $Entity.Recent = [string]$Row.Recent
        }
        $Entity
    }

    if ($PSCmdlet.ShouldProcess($CustomerId, 'Update the Account Monitoring baseline')) {
        $null = Add-CIPPAzDataTableEntity @Table -Entity @($Entities) -Force
    }
}
