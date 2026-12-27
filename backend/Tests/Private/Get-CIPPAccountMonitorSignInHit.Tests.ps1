BeforeDiscovery {
    $BackendRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $Fixtures = Get-Content -Raw (Join-Path $BackendRoot 'Tests/Fixtures/AccountMonitor/SignIns.json') | ConvertFrom-Json
    $Cases = foreach ($Case in $Fixtures.Cases) { @{ Name = $Case.Name; Expect = @($Case.Expect) } }
}

BeforeAll {
    $script:BackendRoot = $BackendRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $script:OriginalRoot = $env:CIPPRootPath
    $env:CIPPRootPath = $BackendRoot
    $script:Rules = Get-Content -Raw (Join-Path $BackendRoot 'Config/AccountMonitorRules.json') | ConvertFrom-Json
    . (Join-Path $BackendRoot 'Modules/CIPPCore/Public/AccountMonitor/Get-CIPPAccountMonitorSignInHit.ps1')

    $script:FixturePath = Join-Path $BackendRoot 'Tests/Fixtures/AccountMonitor/SignIns.json'
    $script:User = '11111111-1111-1111-1111-111111111111'
    $script:Covered = @((Get-Content -Raw $script:FixturePath | ConvertFrom-Json).Cases.Expect)
    # read fresh per run: the function adds to the state it is given
    $script:Check = {
        param($Name, [bool]$Learning = $false, [bool]$ClientLearning = $false)
        $Fixtures = Get-Content -Raw $script:FixturePath | ConvertFrom-Json -AsHashtable
        $Case = @($Fixtures.Cases).Where({ $_.Name -eq $Name })[0]
        $SignIns = foreach ($SignIn in $Case.SignIns) {
            [pscustomobject]@{
                Id = $SignIn.Id; Time = [long]$SignIn.Time; IP = $SignIn.IP; Success = $SignIn.Success; SessionId = $SignIn.SessionId; DeviceCode = $SignIn.DeviceCode -eq $true; Client = $SignIn.Client
                UserId = $script:User; UserPrincipalName = $SignIn.UserPrincipalName ?? 'adele@contoso.com'
            }
        }
        $Geo = @{}
        foreach ($Address in $Fixtures.Geo.Keys) { $Geo[$Address] = [pscustomobject]$Fixtures.Geo[$Address] }
        $State = @{
            Recent = @{ $script:User = [System.Collections.Generic.List[object]]::new() }
            Spray  = @{}
            Clients = @{ Known = @{ 'windows/edge' = 1 }; Learning = $ClientLearning }
        }
        foreach ($Entry in $Case.Recent) { $State.Recent[$script:User].Add($Entry) }
        if ($Case.Spray) {
            foreach ($Address in @($Case.Spray.Keys)) { $State.Spray[$Address] = @{ Users = [System.Collections.Generic.List[string]]::new([string[]]$Case.Spray[$Address].Users); Last = $Case.Spray[$Address].Last } }
        }
        $State.Hits = @(Get-CIPPAccountMonitorSignInHit -SignIns $SignIns -Geo $Geo -Baselines @{ $script:User = @{ Learning = $Learning; Data = $Fixtures.Baseline } } -Recent $State.Recent -Spray $State.Spray -Clients $State.Clients -BadAddresses ($Case.Bad ?? @{}) -Rules $script:Rules)
        $State
    }
}

AfterAll {
    $env:CIPPRootPath = $script:OriginalRoot
}

Describe 'Get-CIPPAccountMonitorSignInHit' {
    It 'finds <Expect> for: <Name>' -ForEach $Cases {
        $State = & $script:Check $Name

        @($State.Hits.Rule | Sort-Object) | Should -Be @($Expect | Sort-Object)
    }

    It 'has a fixture for <_>' -ForEach 'SessionReuse', 'RiskyAddress', 'SprayThenSuccess', 'NewCountryAndNetwork', 'DeviceCodeNewNetwork', 'ImpossibleTravel', 'NewClient' {
        $_ | Should -BeIn $script:Covered
    }

    It 'marks hits that rest on a baseline still being learned, and no others' {
        (& $script:Check 'new country and new network after a long flight' $true).Hits[0].Learning | Should -BeTrue
        (& $script:Check 'new country and new network after a long flight' $false).Hits[0].Learning | Should -BeFalse
        $Travel = (& $script:Check 'sign-in from Dublin fifteen minutes after one from Rotterdam' $true).Hits
        $Travel.Where({ $_.Rule -eq 'NewCountryAndNetwork' }).Learning | Should -BeTrue
        $Travel.Where({ $_.Rule -in 'RiskyAddress', 'ImpossibleTravel' }).Learning | Should -Be @($false, $false)
        (& $script:Check 'session used from a hosting network new to the account' $true).Hits.Where({ $_.Rule -eq 'SessionReuse' }).Learning | Should -BeFalse
        (& $script:Check 'success after failures for many users from one address' $true).Hits[0].Learning | Should -BeFalse
    }

    It 'remembers a new client, and marks the hit as learning only while the tenant''s clients are being learned' {
        $State = & $script:Check 'sign-in from a client nobody in the tenant has used'
        $State.Hits[0].Details.Client | Should -Be '/axios'
        $State.Hits[0].Learning | Should -BeFalse
        $State.Clients.Known.ContainsKey('/axios') | Should -BeTrue
        (& $script:Check 'sign-in from a client nobody in the tenant has used' $false $true).Hits[0].Learning | Should -BeTrue
    }

    It 'adds successful sign-ins to the recent list and failed ones to the spray counts' {
        $State = & $script:Check 'success after failures for many users from one address'

        $State.Recent[$script:User].Count | Should -Be 1
        $State.Recent[$script:User][0].S | Should -Be 'E'
        $State.Spray['203.0.113.6'].Users.Count | Should -Be 5
        $State.Hits[0].Details.FailedUsers | Should -Be 5
    }

    It 'keeps one recent entry per session and address, with the latest sign-in last' {
        $Rules = Get-Content -Raw (Join-Path $script:BackendRoot 'Config/AccountMonitorRules.json') | ConvertFrom-Json
        $Make = { param($Id, $Time, $IP, $Session) [pscustomobject]@{ Id = $Id; Time = $Time; IP = $IP; Success = $true; SessionId = $Session; UserId = 'u1'; UserPrincipalName = 'adele@contoso.com' } }
        $Recent = @{}
        $null = @(Get-CIPPAccountMonitorSignInHit -SignIns @((& $Make 'a' 100 '203.0.113.5' 'S1'), (& $Make 'b' 200 '203.0.113.9' 'S1'), (& $Make 'c' 300 '203.0.113.5' 'S1'), (& $Make 'd' 400 '203.0.113.5' 'S1')) -Recent $Recent -Rules $Rules)

        $Recent['u1'].Count | Should -Be 2
        $Recent['u1'][1].IP | Should -Be '203.0.113.5'
        $Recent['u1'][1].T | Should -Be 400
        $Recent['u1'][0].IP | Should -Be '203.0.113.9'
    }

    It 'measures Rotterdam to Dublin as about 750 km' {
        $Hit = (& $script:Check 'sign-in from Dublin fifteen minutes after one from Rotterdam').Hits.Where({ $_.Rule -eq 'ImpossibleTravel' })[0]

        $Hit.Details.Kilometers | Should -BeGreaterThan 720
        $Hit.Details.Kilometers | Should -BeLessThan 780
        $Hit.Details.Minutes | Should -Be 15
    }

    It 'reports how far and how fast for impossible travel' {
        $Hit = (& $script:Check 'new country and new network, far away soon after the last sign-in').Hits.Where({ $_.Rule -eq 'ImpossibleTravel' })[0]

        $Hit.Details.Kilometers | Should -BeGreaterThan 10400
        $Hit.Details.Kilometers | Should -BeLessThan 10600
        $Hit.Details.Minutes | Should -Be 60
        $Hit.Details.FromCountry | Should -Be 'NL'
        $Hit.Details.Country | Should -Be 'SG'
    }
}
