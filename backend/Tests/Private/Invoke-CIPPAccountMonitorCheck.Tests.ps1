BeforeAll {
    $BackendRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $script:OriginalRoot = $env:CIPPRootPath
    $env:CIPPRootPath = $BackendRoot
    $script:Rules = Get-Content -Raw (Join-Path $BackendRoot 'Config/AccountMonitorRules.json') | ConvertFrom-Json
    foreach ($Name in 'Get-CIPPAccountMonitorEventHit', 'Get-CIPPAccountMonitorSignInHit', 'Get-CIPPAccountMonitorClient', 'Find-CIPPMaliciousHost', 'Get-CIPPAccountMonitorRules', 'Invoke-CIPPAccountMonitorCheck') {
        . (Join-Path $BackendRoot "Modules/CIPPCore/Public/AccountMonitor/$Name.ps1")
    }
    foreach ($Name in 'Get-CIPPBecHeuristics', 'ConvertTo-CIPPBecHostAddress', 'Find-CIPPBecApprovedTravel') {
        . (Join-Path $BackendRoot "Modules/CIPPCore/Public/BEC/$Name.ps1")
    }

    function Get-CIPPTable { param($TableName) @{ Name = $TableName } }
    function Get-CIPPAzDataTableEntity { param($Name, $Filter, $Property) }
    function Add-CIPPAzDataTableEntity { param($Name, $Entity, [switch]$Force) }
    function Get-CIPPGeoIPLocationBatch { param($IPs) }
    function Get-CIPPBecRogueAppFeed { [pscustomobject]@{ Apps = @{} } }
    function Get-CIPPBecTravelWindows { param($TenantFilter, $UserId, $UserPrincipalName) }
    function Set-CIPPAccountMonitorBaseline { param($TenantFilter, $CustomerId, $SignIns, $Rows, $Baselines, $Recent, $Names, $Geo, $Config) }

    $script:User = '11111111-1111-1111-1111-111111111111'
    $script:SignIn = {
        param($IP, $Operation = 'UserLoggedIn', $Session = 'A', $Id = 'e1')
        [pscustomobject]@{
            Id = $Id; CreationTime = '2026-12-10T09:00:00'; Workload = 'AzureActiveDirectory'; Operation = $Operation
            UserKey = $script:User; UserId = 'Adele@contoso.com'; ClientIP = $IP
            DeviceProperties = @(@{ Name = 'OS'; Value = 'Windows' }, @{ Name = 'SessionId'; Value = $Session })
            ExtendedProperties = @(@{ Name = 'RequestType'; Value = 'OAuth2:Authorize' })
        }
    }
    $script:Run = { param($Records) Invoke-CIPPAccountMonitorCheck -TenantFilter 'contoso.com' -CustomerId 'g1' -Records $Records -Settings $script:Settings }
}

AfterAll {
    $env:CIPPRootPath = $script:OriginalRoot
}

Describe 'Invoke-CIPPAccountMonitorCheck' {
    BeforeEach {
        $script:Written = [System.Collections.Generic.List[object]]::new()
        $script:Order = [System.Collections.Generic.List[string]]::new()
        $script:Stored = @{}
        $script:AccountMonitorDomains = $null
        $script:Settings = $null
        Mock Get-CIPPAzDataTableEntity { $script:Stored["$Name|$Filter"] }
        Mock Add-CIPPAzDataTableEntity { $script:Order.Add($Name); foreach ($Row in @($Entity)) { $script:Written.Add([pscustomobject]@{ Table = $Name; Row = $Row }) } }
        Mock Get-CIPPGeoIPLocationBatch {
            @{
                '203.0.113.5'  = [pscustomobject]@{ AS = 'AS64500 Home ISP'; CountryOrRegion = 'NL'; Lat = 52.37; Lon = 4.9; Proxy = $false; Hosting = $false }
                '198.51.100.7' = [pscustomobject]@{ AS = 'AS64510 Cloud Host'; CountryOrRegion = 'SG'; Lat = 1.35; Lon = 103.82; Proxy = $false; Hosting = $true }
            }
        }
        Mock Get-CIPPBecTravelWindows { [pscustomobject]@{ Data = @() } }
        Mock Set-CIPPAccountMonitorBaseline { $script:Order.Add('Baseline') }
        $script:Baseline = [pscustomobject]@{
            LearningUntil = '2026-01-01T00:00:00.0000000Z'
            Data          = '{"IPs":{"203.0.113.5":{"FirstSeen":1,"LastSeen":2,"SignIns":40}},"ASNs":{"64500":{"FirstSeen":1,"LastSeen":2,"SignIns":40}},"Countries":{"NL":{"FirstSeen":1,"LastSeen":2,"SignIns":40}}}'
        }
        $script:Stored["AccountMonitorBaseline|PartitionKey eq 'g1' and RowKey eq '$($script:User)'"] = $script:Baseline
    }

    It 'writes a hit row keyed by time, event and rule, with its weight' {
        & $script:Run @(& $script:SignIn '198.51.100.7:443')

        $Hits = @($script:Written).Where({ $_.Table -eq 'AccountMonitorHits' }).Row
        @($Hits.Rule | Sort-Object) | Should -Be @('NewCountryAndNetwork', 'RiskyAddress')
        $Hit = @($Hits).Where({ $_.Rule -eq 'RiskyAddress' })[0]
        $Hit.PartitionKey | Should -Be 'g1'
        $Hit.RowKey | Should -Be '1796893200_e1_RiskyAddress'
        $Hit.Weight | Should -Be $script:Rules.weights.RiskyAddress
        $Hit.UserPrincipalName | Should -Be 'adele@contoso.com'
        $Hit.UserId | Should -Be $script:User
        $Hit.Learning | Should -BeFalse
        ($Hit.Details | ConvertFrom-Json).IP | Should -Be '198.51.100.7'
    }

    It 'names a sign-in that says "Not Available" from another sign-in, then the baseline, then the object id' {
        $Unnamed = & $script:SignIn '198.51.100.7' 'UserLoggedIn' 'A' 'e2'
        $Unnamed.UserId = 'Not Available'
        $Named = & $script:SignIn '203.0.113.5'
        $Named.UserId = 'adele.vance@contoso.com'
        & $script:Run @($Named, $Unnamed)
        @($script:Written).Where({ $_.Table -eq 'AccountMonitorHits' }).Row.UserPrincipalName | Sort-Object -Unique | Should -Be 'adele.vance@contoso.com'

        $script:Written.Clear()
        $script:Baseline | Add-Member -NotePropertyName UserPrincipalName -NotePropertyValue 'Adele@contoso.com'
        & $script:Run @($Unnamed)
        @($script:Written).Where({ $_.Table -eq 'AccountMonitorHits' }).Row.UserPrincipalName | Sort-Object -Unique | Should -Be 'adele@contoso.com'

        $script:Written.Clear()
        $script:Baseline.UserPrincipalName = 'Not Available'
        & $script:Run @($Unnamed)
        @($script:Written).Where({ $_.Table -eq 'AccountMonitorHits' }).Row.UserPrincipalName | Sort-Object -Unique | Should -Be $script:User
    }

    It 'writes hits first, then the recent sign-ins, then the baseline' {
        & $script:Run @(& $script:SignIn '198.51.100.7')

        @($script:Order) | Should -Be @('AccountMonitorHits', 'AccountMonitorSignIns', 'Baseline')
        Should -Invoke Set-CIPPAccountMonitorBaseline -Times 1 -Exactly -ParameterFilter { $Rows[$script:User] -eq $script:Baseline -and @($SignIns).Count -eq 1 }
    }

    It 'marks baseline hits as learning for a new account with little history, until it has enough days or sign-ins' {
        $script:Baseline.Data = $script:Baseline.Data -replace '"SignIns":40', '"SignIns":2'
        $script:Baseline.LearningUntil = [datetime]::UtcNow.AddDays(10).ToString('o')
        & $script:Run @(& $script:SignIn '198.51.100.7')
        @($script:Written).Where({ $_.Table -eq 'AccountMonitorHits' -and $_.Row.Rule -eq 'NewCountryAndNetwork' }).Row.Learning | Should -Be $true

        $script:Written.Clear()
        $script:Baseline.LearningUntil = [datetime]::UtcNow.AddDays(-1).ToString('o')
        & $script:Run @(& $script:SignIn '198.51.100.7' 'UserLoggedIn' 'A' 'e9')
        @($script:Written).Where({ $_.Table -eq 'AccountMonitorHits' }).Row.Learning | Should -Not -Contain $true
    }

    It 'remembers the sign-in so the same session from another network is found on a later poll' {
        # the recent sign-ins are saved on the baseline row, so the next poll reads them with the baseline
        Mock Set-CIPPAccountMonitorBaseline { $script:SavedRecent = $Recent }
        & $script:Run @(& $script:SignIn '203.0.113.5')
        @($script:Written).Where({ $_.Table -eq 'AccountMonitorHits' }).Count | Should -Be 0
        @($script:SavedRecent[$script:User]).Count | Should -Be 1

        $Entry = $script:SavedRecent[$script:User][0]
        $Entry.T = [datetimeoffset]::UtcNow.ToUnixTimeSeconds()
        $script:Baseline | Add-Member -NotePropertyName Recent -NotePropertyValue (ConvertTo-Json -InputObject @($Entry) -Compress) -Force
        $script:Written.Clear()
        & $script:Run @(& $script:SignIn '198.51.100.7' 'UserLoggedIn' 'A' 'e2')
        @($script:Written).Where({ $_.Table -eq 'AccountMonitorHits' }).Row.Rule | Should -Contain 'SessionReuse'
    }

    It 'keeps failed sign-ins per address and nothing else about them' {
        $Failed = & $script:SignIn '203.0.113.5' 'UserLoginFailed'
        $Failed.UserKey = 'Not Available'
        $Failed.CreationTime = [datetime]::UtcNow.AddMinutes(-5).ToString('yyyy-MM-ddTHH:mm:ss')
        & $script:Run @($Failed)

        $Row = @($script:Written).Where({ $_.Row.RowKey -eq 'FailedSignIns' })[0].Row
        ($Row.Data | ConvertFrom-Json).'203.0.113.5'.Users | Should -Be @('Adele@contoso.com')
        @($script:Written).Where({ $_.Table -eq 'AccountMonitorSignIns' }).Count | Should -Be 1
    }

    It 'drops a spray hit from an address another account of the tenant already uses, and reads the tenant once per address' {
        $Recently = [datetimeoffset]::UtcNow.AddMinutes(-10).ToUnixTimeSeconds()
        $script:Stored["AccountMonitorSignIns|PartitionKey eq 'g1' and RowKey eq 'FailedSignIns'"] = [pscustomobject]@{ Data = (@{ '198.51.100.7' = @{ Users = @('a@contoso.com', 'b@contoso.com', 'c@contoso.com', 'd@contoso.com', 'e@contoso.com'); Last = $Recently } } | ConvertTo-Json -Depth 3) }
        $SignIn = & $script:SignIn '198.51.100.7'
        $SignIn.CreationTime = [datetime]::UtcNow.AddMinutes(-5).ToString('yyyy-MM-ddTHH:mm:ss')
        & $script:Run @($SignIn)
        @($script:Written).Where({ $_.Table -eq 'AccountMonitorHits' }).Row.Rule | Should -Contain 'SprayThenSuccess'

        $script:Written.Clear()
        $script:Stored["AccountMonitorBaseline|PartitionKey eq 'g1'"] = @([pscustomobject]@{ RowKey = 'another-account'; Data = '{"IPs":{"198.51.100.7":{"FirstSeen":1,"LastSeen":2,"SignIns":9}}}' })
        & $script:Run @($SignIn)
        @($script:Written).Where({ $_.Table -eq 'AccountMonitorHits' }).Row.Rule | Should -Not -Contain 'SprayThenSuccess'
        $Saved = @($script:Written).Where({ $_.Row.RowKey -eq 'FailedSignIns' })[0].Row
        ($Saved.Data | ConvertFrom-Json).'198.51.100.7'.Known | Should -BeTrue

        $script:Stored["AccountMonitorSignIns|PartitionKey eq 'g1' and RowKey eq 'FailedSignIns'"] = [pscustomobject]@{ Data = $Saved.Data }
        & $script:Run @($SignIn)
        # the first two runs read the tenant; the third knows the address
        Should -Invoke Get-CIPPAzDataTableEntity -Times 2 -Exactly -ParameterFilter { $Filter -eq "PartitionKey eq 'g1'" }
    }

    It 'flags a client the tenant has not used, as learning until the tenant''s clients are learned, and remembers it' {
        $Scripted = & $script:SignIn '203.0.113.5'
        $Scripted.ExtendedProperties = @(@{ Name = 'UserAgent'; Value = 'axios/1.7.2' })
        $Hit = @(& $script:Run @($Scripted)).Where({ $_.Rule -eq 'NewClient' })[0]
        $Hit.Learning | Should -BeTrue
        $Row = @($script:Written).Where({ $_.Row.RowKey -eq 'Clients' })[0].Row
        ($Row.Data | ConvertFrom-Json).'windows/axios' | Should -BeGreaterThan 0
        ([datetimeoffset]$Row.LearningUntil).UtcDateTime | Should -BeGreaterThan ([datetime]::UtcNow.AddDays(6))

        $script:Stored["AccountMonitorSignIns|PartitionKey eq 'g1' and RowKey eq 'Clients'"] = [pscustomobject]@{ LearningUntil = '2026-12-01T00:00:00.0000000Z'; Data = '{"windows/edge":1}' }
        $Hit = @(& $script:Run @($Scripted)).Where({ $_.Rule -eq 'NewClient' })[0]
        $Hit.Learning | Should -BeFalse
        $Hit.Weight | Should -Be $script:Rules.weights.NewClient
        ($Hit.Details | ConvertFrom-Json).Client | Should -Be 'windows/axios'
    }

    It 'drops a new country hit when the user has an approved trip there' {
        Mock Get-CIPPBecTravelWindows { [pscustomobject]@{ Data = @([pscustomobject]@{ PolicyName = 'Trip'; Countries = @('SG'); Start = '2026-12-01T00:00:00Z'; End = '2026-12-20T00:00:00Z' }) } }
        & $script:Run @(& $script:SignIn '198.51.100.7')

        @($script:Written).Where({ $_.Table -eq 'AccountMonitorHits' }).Row.Rule | Should -Be @('RiskyAddress')
    }

    It 'drops forwarding to one of the tenant''s own domains' {
        $Forward = {
            param($To)
            [pscustomobject]@{ Id = 'x1'; CreationTime = '2026-12-10T09:00:00'; Workload = 'Exchange'; Operation = 'Set-Mailbox'; UserId = 'adele@contoso.com'; Parameters = @(@{ Name = 'ForwardingSmtpAddress'; Value = "smtp:$To" }) }
        }
        $script:Stored["Domains|PartitionKey eq 'TenantDomains' and TenantGUID eq 'g1'"] = @([pscustomobject]@{ RowKey = 'contoso.nl' })

        & $script:Run @(& $Forward 'adele@contoso.nl')
        @($script:Written).Row.Rule | Should -Be @('MailboxChange')

        $script:Written.Clear()
        & $script:Run @(& $Forward 'drop@evil.example')
        @($script:Written.Row.Rule | Sort-Object) | Should -Be @('ExternalForwarding', 'MailboxChange')
        Should -Invoke Set-CIPPAccountMonitorBaseline -Times 0 -Exactly
    }

    It 'ignores <Name>' -ForEach @(
        @{ Name = 'guests'; Upn = 'tech_partner.com#EXT#@contoso.onmicrosoft.com' }
        @{ Name = 'accounts from another organisation, such as GDAP technicians'; Upn = 'tech@partner.com' }
    ) {
        $script:Stored["Domains|PartitionKey eq 'TenantDomains' and TenantGUID eq 'g1'"] = @([pscustomobject]@{ RowKey = 'contoso.com' }, [pscustomobject]@{ RowKey = 'contoso.onmicrosoft.com' })
        $SignIn = & $script:SignIn '198.51.100.7'
        $SignIn.UserId = $Upn
        $Forward = [pscustomobject]@{ Id = 'x3'; CreationTime = '2026-12-10T09:00:00'; Workload = 'Exchange'; Operation = 'Set-Mailbox'; UserId = $Upn; Parameters = @(@{ Name = 'ForwardingSmtpAddress'; Value = 'smtp:drop@evil.example' }) }
        & $script:Run @($SignIn, $Forward)

        Should -Invoke Add-CIPPAzDataTableEntity -Times 0 -Exactly
        Should -Invoke Set-CIPPAccountMonitorBaseline -Times 0 -Exactly
    }

    It 'checks nothing an account on the not monitored list does, by name or wildcard' {
        $script:Settings = @{ IgnoredAccounts = '["msp-*@contoso.com"]' }
        $SignIn = & $script:SignIn '198.51.100.7'
        $SignIn.UserId = 'MSP-admin@contoso.com'
        $Forward = [pscustomobject]@{ Id = 'x4'; CreationTime = '2026-12-10T09:00:00'; Workload = 'Exchange'; Operation = 'Set-Mailbox'; UserId = 'msp-admin@contoso.com'; Parameters = @(@{ Name = 'ForwardingSmtpAddress'; Value = 'smtp:drop@evil.example' }) }
        & $script:Run @($SignIn, $Forward)

        Should -Invoke Add-CIPPAzDataTableEntity -Times 0 -Exactly
        Should -Invoke Set-CIPPAccountMonitorBaseline -Times 0 -Exactly

        & $script:Run @(& $script:SignIn '198.51.100.7')
        @($script:Written).Where({ $_.Table -eq 'AccountMonitorHits' }).Row.Rule | Should -Contain 'RiskyAddress'
    }

    It 'still checks the tenant''s own accounts when its domains are known' {
        $script:Stored["Domains|PartitionKey eq 'TenantDomains' and TenantGUID eq 'g1'"] = @([pscustomobject]@{ RowKey = 'contoso.com' })
        & $script:Run @(& $script:SignIn '198.51.100.7')

        @($script:Written).Where({ $_.Table -eq 'AccountMonitorHits' }).Row.Rule | Should -Contain 'RiskyAddress'
    }

    It 'drops the hits of rules that are switched off' {
        $script:Settings = @{ DisabledRules = '["RiskyAddress","ExternalForwarding"]' }
        $Forward = [pscustomobject]@{ Id = 'x4'; CreationTime = '2026-12-10T09:00:00'; Workload = 'Exchange'; Operation = 'Set-Mailbox'; UserId = 'adele@contoso.com'; Parameters = @(@{ Name = 'ForwardingSmtpAddress'; Value = 'smtp:drop@evil.example' }) }
        & $script:Run @((& $script:SignIn '198.51.100.7'), $Forward)

        @($script:Written).Where({ $_.Table -eq 'AccountMonitorHits' }).Row.Rule | Sort-Object | Should -Be @('MailboxChange', 'NewCountryAndNetwork')
    }

    It 'writes nothing for activity no rule cares about' {
        & $script:Run @([pscustomobject]@{ Id = 'x2'; CreationTime = '2026-12-10T09:00:00'; Workload = 'Exchange'; Operation = 'Set-Mailbox'; UserId = 'adele@contoso.com'; Parameters = @(@{ Name = 'AuditEnabled'; Value = 'True' }) })

        Should -Invoke Add-CIPPAzDataTableEntity -Times 0 -Exactly
    }
}

Describe 'Find-CIPPMaliciousHost' {
    BeforeAll {
        $script:Lists = @($script:Rules.badAddressLists)
        $script:First = { param($List, $Pattern) @([System.IO.File]::ReadAllLines((Join-Path $env:CIPPRootPath "Config/MaliciousHostLists/$List.txt"))).Where({ $_ -match $Pattern }, 'First')[0] }
    }

    It 'ships every list the rules name' {
        foreach ($List in $script:Lists) { Join-Path $env:CIPPRootPath "Config/MaliciousHostLists/$List.txt" | Should -Exist }
    }

    It 'finds an address inside a listed IPv4 range' {
        $Range = & $script:First 'tor-exit-nodes' '^\d+\.\d+\.\d+\.\d+/32$'
        Find-CIPPMaliciousHost -Address ($Range -replace '/32$') -Lists $script:Lists | Should -Be 'tor-exit-nodes'

        $Wide = & $script:First 'spamhaus' '^\d+\.\d+\.\d+\.0/2[0-4]$'
        Find-CIPPMaliciousHost -Address ($Wide -replace '\.0/\d+$', '.77') -Lists @('spamhaus') | Should -Be 'spamhaus'
    }

    It 'returns nothing for <_>' -ForEach '192.0.2.1', '2001:db8::1', 'not an address' {
        Find-CIPPMaliciousHost -Address $_ -Lists $script:Lists | Should -BeNullOrEmpty
    }
}
