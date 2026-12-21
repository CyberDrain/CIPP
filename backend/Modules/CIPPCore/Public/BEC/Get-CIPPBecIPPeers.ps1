function Get-CIPPBecIPPeers {
    <#
    .SYNOPSIS
        Finds the other accounts in the tenant that signed in from each address.
    .DESCRIPTION
        During the window, Graph reads the first page of the tenant's sign-ins (interactive and
        non-interactive) from each IP, in slices of at most 7 days: a sign-in search costs Graph the
        time range it covers, not the rows it returns, and a longer one lands in Graph's 504s. Pages are
        not followed: an office egress address can carry tens of thousands of token refreshes and the
        first 999 already show who uses it. Before the window comes from one unified audit log search
        for every address: the sign-in log keeps 30 days at most, so a 30-day window leaves it nothing
        before, and the audit log keeps the interactive logons for 180. It answers two opposite questions:
        - Many colleagues on the address before the window: an office or VPN exit - evidence the user's.
        - Other accounts on it only during the window, with no history: the attacker reaching further.
        An IPv6 address is looked up by its /64 (every device on a LAN has its own address inside the
        LAN's /64, so colleagues never share the exact address); addresses of one /64 share a lookup.
        Returns a hashtable keyed by IP: { IP, Network, OtherUsers, OtherUsersBefore,
        OtherUsersInWindowOnly, Users[], Accounts[], Sampled, Error }. Network is the /64 looked up
        (null for IPv4). Accounts carries, per other account, its successful and failed sign-ins and
        first/last seen (the blast radius of an attacker address). The investigated user is excluded
        from every count.
    .PARAMETER TenantFilter
        Tenant default domain name.
    .PARAMETER UserId
        The investigated user's object id (excluded from the counts).
    .PARAMETER IPs
        The addresses to look up (host form, no port).
    .PARAMETER StartDate
        How far back to look (UTC) - the baseline start.
    .PARAMETER WindowStart
        The start of the investigation window (UTC), which splits "before" from "in window".
    .PARAMETER UserPrincipalName
        The investigated user's UPN: excluded from the audit log history (it names users by UPN) and its anchor mailbox.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$TenantFilter,
        [Parameter(Mandatory = $true)][string]$UserId,
        [string[]]$IPs = @(),
        [Parameter(Mandatory = $true)][datetime]$StartDate,
        [Parameter(Mandatory = $true)][datetime]$WindowStart,
        [string]$UserPrincipalName
    )

    $Result = @{}
    $Targets = @($IPs | Where-Object { $_ } | Select-Object -Unique)
    if ($Targets.Count -eq 0) { return $Result }

    # one lookup per IPv4 address or IPv6 /64
    $Lookups = [ordered]@{}
    foreach ($Target in $Targets) {
        $IP = [string]$Target
        $Net = ConvertTo-CIPPBecHostAddress -Address $IP -Network
        $Prefix = $null
        if ($Net -like '*/64') {
            $Bytes = ([System.Net.IPAddress]::Parse(($Net -replace '/64$'))).GetAddressBytes()
            $Prefix = (@(0..3 | ForEach-Object { '{0:x}' -f (([int]$Bytes[2 * $_] -shl 8) -bor [int]$Bytes[2 * $_ + 1]) }) -join ':') + ':'
            # ponytail: sign-ins store the compressed form, so a /64 with a run of zero groups ("2001:db8:0:0:")
            # can't be matched by prefix text - those fall back to the exact address
            if ($Prefix -match '(^|:)0:0:') { $Net = $null; $Prefix = $null }
        } else { $Net = $null }
        $Key = if ($Net) { $Net } else { $IP }
        if (-not $Lookups.Contains($Key)) { $Lookups[$Key] = [pscustomobject]@{ Network = $Net; Prefix = $Prefix; Address = $IP; IPs = [System.Collections.Generic.List[string]]::new() } }
        $Lookups[$Key].IPs.Add($IP)
    }

    $Window = $WindowStart.ToUniversalTime()
    $Slices = @(for ($Edge = $Window; $Edge -lt [datetime]::UtcNow; $Edge = $Edge.AddDays(7)) { $Edge })
    $Select = 'userId,userPrincipalName,createdDateTime,status,ipAddress'
    $AnyType = "signInEventTypes/any(t: t eq 'interactiveUser' or t eq 'nonInteractiveUser')"
    $Requests = [System.Collections.Generic.List[object]]::new()
    $GroupOf = @{}
    $Groups = @($Lookups.Values)
    $State = @(foreach ($Group in $Groups) {
            [pscustomobject]@{
                Before   = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
                During   = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
                Accounts = @{}
                Sampled  = $false
                Error    = $null
            }
        })
    for ($i = 0; $i -lt $Groups.Count; $i++) {
        $Group = $Groups[$i]
        $Match = if ($Group.Prefix) {
            "startswith(ipAddress,'$(ConvertTo-CIPPODataFilterValue -Value $Group.Prefix -Type String)')"
        } else {
            "ipAddress eq '$(ConvertTo-CIPPODataFilterValue -Value $Group.Address -Type String)'"
        }
        for ($s = 0; $s -lt $Slices.Count; $s++) {
            $Until = if ($s -lt $Slices.Count - 1) { " and createdDateTime lt $($Slices[$s + 1].ToString('yyyy-MM-ddTHH:mm:ssZ'))" }
            $GroupOf["w$($i)s$s"] = $i
            $Requests.Add(@{ id = "w$($i)s$s"; method = 'GET'; url = "auditLogs/signIns?`$filter=$Match and createdDateTime ge $($Slices[$s].ToString('yyyy-MM-ddTHH:mm:ssZ'))$Until and $AnyType&`$top=999&`$select=$Select" })
        }
    }

    # called once per response or per group, never per row
    $Fold = {
        param($i, $SignIns)
        $Group = $Groups[$i]
        $Acc = $State[$i]
        foreach ($SignIn in $SignIns) {
            if (-not $SignIn -or -not $SignIn.userId -or $SignIn.userId -eq $UserId) { continue }
            if ($Group.Network -and $SignIn.ipAddress -and (ConvertTo-CIPPBecHostAddress -Address ([string]$SignIn.ipAddress) -Network) -ne $Group.Network) { continue }
            $Who = if ($SignIn.userPrincipalName) { [string]$SignIn.userPrincipalName } else { [string]$SignIn.userId }
            $When = try { ([datetime]$SignIn.createdDateTime).ToUniversalTime() } catch { $null }
            if ($When -and $When -lt $Window) { $null = $Acc.Before.Add($Who) } else { $null = $Acc.During.Add($Who) }
            $Key = $Who.ToLowerInvariant()
            if (-not $Acc.Accounts.ContainsKey($Key)) { $Acc.Accounts[$Key] = [pscustomobject]@{ UserPrincipalName = $Who; UserId = [string]$SignIn.userId; Successful = 0; Failed = 0; FirstSeen = $null; LastSeen = $null } }
            $Account = $Acc.Accounts[$Key]
            if ([int]$SignIn.status.errorCode -eq 0) { $Account.Successful++ } else { $Account.Failed++ }
            if ($When) {
                $Stamp = $When.ToString('yyyy-MM-ddTHH:mm:ssZ')
                if (-not $Account.FirstSeen -or $Stamp -lt $Account.FirstSeen) { $Account.FirstSeen = $Stamp }
                if (-not $Account.LastSeen -or $Stamp -gt $Account.LastSeen) { $Account.LastSeen = $Stamp }
            }
        }
    }

    # one $batch at a time, folded before the next: a page holds up to 999 sign-ins
    for ($c = 0; $c -lt $Requests.Count; $c += 20) {
        $Chunk = $Requests.GetRange($c, [Math]::Min(20, $Requests.Count - $c))
        foreach ($Response in @(New-GraphBulkRequest -Requests @($Chunk) -tenantid $TenantFilter -asapp $true -Version 'beta' -NoPaginateIds @($Chunk.id))) {
            $i = $GroupOf[[string]$Response.id]
            if ($null -eq $i) { continue }
            if ($Response.body.'@odata.nextLink') { $State[$i].Sampled = $true }
            if ([int]$Response.status -ge 400) {
                if ($null -eq $State[$i].Error) { $State[$i].Error = [string]$Response.body.error.message }
                continue
            }
            & $Fold $i $Response.body.value
        }
    }

    # history routed to its address group as it is read: by host address, or by /64 for a network group
    $GroupOfIP = @{}
    $GroupOfNetwork = @{}
    $GroupHistory = @(for ($i = 0; $i -lt $Groups.Count; $i++) {
            foreach ($IP in $Groups[$i].IPs) { $GroupOfIP[$IP] = $i }
            if ($Groups[$i].Network) { $GroupOfNetwork[$Groups[$i].Network] = $i }
            , [System.Collections.Generic.List[object]]::new()
        })
    $HistoryError = $null
    if ($Window -gt $StartDate.ToUniversalTime()) {
        try {
            $AuditParams = @{ TenantFilter = $TenantFilter; StartDate = $StartDate; EndDate = $Window; IPAddresses = @($Targets); RecordType = 'AzureActiveDirectoryStsLogon'; RawAuditData = $true }
            if ($UserPrincipalName) { $AuditParams.Anchor = $UserPrincipalName }
            $Audit = Search-CIPPBecAuditLog @AuditParams
            $HistoryFields = [string[]]@('UserId', 'UserKey', 'CreationTime', 'ClientIP', 'Operation')
            foreach ($Record in @($Audit.Records)) {
                $AD = try { [CIPP.CippJson]::ConvertFromJson($Record.AuditData, $HistoryFields) } catch { $null }
                $Who = [string]$AD.UserId
                if (-not $Who -or $Who -eq 'Not Available' -or $Who -eq $UserId -or $Who -eq $UserPrincipalName -or [string]$AD.UserKey -eq $UserId) { continue }
                # the audit log writes UTC without a zone
                $When = [string]$AD.CreationTime
                if ($When -and $When -notmatch '(Z|[+-]\d\d:\d\d)$') { $When = "$($When)Z" }
                $ByIP = $GroupOfIP[[string](ConvertTo-CIPPBecHostAddress -Address $AD.ClientIP)]
                $ByNetwork = $GroupOfNetwork[[string](ConvertTo-CIPPBecHostAddress -Address $AD.ClientIP -Network)]
                if ($null -eq $ByIP -and $null -eq $ByNetwork) { continue }
                $SignIn = [pscustomobject]@{ userId = $Who; userPrincipalName = $Who; ipAddress = [string]$AD.ClientIP; createdDateTime = $When; status = [pscustomobject]@{ errorCode = $(if ($AD.Operation -eq 'UserLoggedIn') { 0 } else { 1 }) } }
                if ($null -ne $ByIP) { $GroupHistory[$ByIP].Add($SignIn) }
                if ($null -ne $ByNetwork -and $ByNetwork -ne $ByIP) { $GroupHistory[$ByNetwork].Add($SignIn) }
            }
            if (-not $Audit.Complete) { $HistoryError = "the audit log history stopped at $($Audit.Cap)" }
            $Audit = $null
        } catch {
            foreach ($List in $GroupHistory) { $List.Clear() }
            $HistoryError = "audit log history: $($_.Exception.Message)"
        }
    }

    for ($i = 0; $i -lt $Groups.Count; $i++) {
        $Group = $Groups[$i]
        $Acc = $State[$i]
        & $Fold $i $GroupHistory[$i]
        $Before = $Acc.Before
        $During = $Acc.During
        # Select-Object -Unique semantics (case-sensitive, current culture), in the same order
        $All = [System.Collections.Generic.List[string]]::new()
        $Seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::CurrentCulture)
        foreach ($Who in $Before) { if ($Seen.Add($Who)) { $All.Add($Who) } }
        foreach ($Who in $During) { if ($Seen.Add($Who)) { $All.Add($Who) } }
        $InWindowOnly = 0
        foreach ($Who in $During) { if (-not $Before.Contains($Who)) { $InWindowOnly++ } }
        foreach ($IP in $Group.IPs) {
            $Result[$IP] = [pscustomobject]@{
                IP                     = $IP
                Network                = $Group.Network
                OtherUsers             = $All.Count
                OtherUsersBefore       = $Before.Count
                OtherUsersInWindowOnly = $InWindowOnly
                Users                  = @($All | Sort-Object)
                # ponytail: capped at 100 per address (an office exit can carry hundreds); the counts above stay exact
                Accounts               = @($Acc.Accounts.Values | Sort-Object -Property LastSeen -Descending | Select-Object -First 100)
                Sampled                = $Acc.Sampled
                Error                  = if ($null -ne $Acc.Error) { $Acc.Error } else { $HistoryError }
            }
        }
    }
    return $Result
}
