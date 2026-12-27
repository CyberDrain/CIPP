BeforeAll {
    $BackendRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    Add-Type -Path (Join-Path $BackendRoot 'Shared/CIPPSharp/bin/CIPPSharp.dll')
    $script:Rules = Get-Content -Raw (Join-Path $BackendRoot 'Config/AccountMonitorRules.json') | ConvertFrom-Json
    . (Join-Path $BackendRoot 'Modules/CIPPCore/Public/AccountMonitor/Set-CIPPAccountMonitorBaseline.ps1')

    function Get-CIPPTable { param($TableName) @{ Name = $TableName } }
    function Add-CIPPAzDataTableEntity { param($Name, $Entity, [switch]$Force) }

    $script:User = '11111111-1111-1111-1111-111111111111'
    $script:SignIn = {
        param($IP, $MinutesAgo = 1, $Success = $true, $UserId = $script:User)
        [pscustomobject]@{ UserId = $UserId; UserPrincipalName = 'adele@contoso.com'; IP = $IP; Time = [datetimeoffset]::UtcNow.AddMinutes(-$MinutesAgo).ToUnixTimeSeconds(); Success = $Success }
    }
    $script:Geo = @{ '203.0.113.5' = [pscustomobject]@{ AS = 'AS64500 Example Net'; CountryOrRegion = 'NL'; Lat = 52.37; Lon = 4.9 } }
    $script:Run = {
        param($SignIns)
        $Rows = @{}
        if ($script:Row) { $Rows[$script:User] = $script:Row }
        Set-CIPPAccountMonitorBaseline -CustomerId 'g1' -SignIns $SignIns -Rows $Rows -Geo $script:Geo -Config $script:Rules.baseline
    }
    $script:RunWith = {
        param($SignIns, $Baselines, $Recent, $Names)
        Set-CIPPAccountMonitorBaseline -CustomerId 'g1' -SignIns $SignIns -Rows @{} -Baselines $Baselines -Recent $Recent -Names $Names -Geo $script:Geo -Config $script:Rules.baseline
    }
    $script:Day = [datetime]::UtcNow.Date
    $script:Unix = { param($DaysAgo) ([datetimeoffset]$script:Day.AddDays(-$DaysAgo)).ToUnixTimeSeconds() }
}

Describe 'Set-CIPPAccountMonitorBaseline' {
    BeforeEach {
        $script:Saved = $null
        $script:Row = $null
        Mock Add-CIPPAzDataTableEntity { $script:Saved = @($Entity) }
    }

    It 'records the IP, network and country of a successful sign-in under the customerId' {
        & $script:Run @(& $script:SignIn '203.0.113.5')

        $script:Saved.Count | Should -Be 1
        $script:Saved[0].PartitionKey | Should -Be 'g1'
        $script:Saved[0].RowKey | Should -Be $script:User
        $Data = $script:Saved[0].Data | ConvertFrom-Json
        $Data.IPs.'203.0.113.5'.SignIns | Should -Be 1
        $Data.IPs.'203.0.113.5'.Country | Should -Be 'NL'
        $Data.IPs.'203.0.113.5'.ASN | Should -Be '64500'
        $Data.IPs.'203.0.113.5'.Lat | Should -Be 52.37
        $Data.IPs.'203.0.113.5'.Lon | Should -Be 4.9
        $script:Saved[0].UserPrincipalName | Should -Be 'adele@contoso.com'
        $Data.ASNs.'64500'.SignIns | Should -Be 1
        $Data.Countries.NL.FirstSeen | Should -Be $Data.Countries.NL.LastSeen
    }

    It 'stores the recent sign-ins on the row, also for an account with nothing to learn, and learns from the parsed baseline given' {
        $Known = @{ Data = @{ IPs = @{ '198.51.100.1' = @{ FirstSeen = (& $script:Unix 3); LastSeen = (& $script:Unix 1); SignIns = 9 } }; ASNs = @{}; Countries = @{} } }
        $Recent = @{ $script:User = [System.Collections.Generic.List[object]]@(@{ T = 1; IP = '198.51.100.9'; S = 'x' }); 'u2' = [System.Collections.Generic.List[object]]@(@{ T = 2; IP = '192.0.2.4' }) }
        & $script:RunWith @(& $script:SignIn '203.0.113.5') @{ $script:User = $Known } $Recent @{ u2 = 'bob@contoso.com' }

        Should -Invoke Add-CIPPAzDataTableEntity -Times 1 -Exactly -ParameterFilter {
            $Adele = @($Entity).Where({ $_.RowKey -eq '11111111-1111-1111-1111-111111111111' })[0]
            $Bob = @($Entity).Where({ $_.RowKey -eq 'u2' })[0]
            (@(($Adele.Data | ConvertFrom-Json -AsHashtable).IPs.Keys | Sort-Object) -join ',') -eq '198.51.100.1,203.0.113.5' -and
            @($Adele.Recent | ConvertFrom-Json)[0].IP -eq '198.51.100.9' -and
            $Bob.UserPrincipalName -eq 'bob@contoso.com' -and
            ($Bob.Data | ConvertFrom-Json -AsHashtable).IPs.Count -eq 0 -and
            @($Bob.Recent | ConvertFrom-Json)[0].IP -eq '192.0.2.4'
        }
    }

    It 'ignores failed sign-ins' {
        & $script:Run @(& $script:SignIn '203.0.113.5' 1 $false)

        Should -Invoke Add-CIPPAzDataTableEntity -Times 0 -Exactly
    }

    It 'starts a learning period for an account it has not seen before' {
        & $script:Run @(& $script:SignIn '203.0.113.5')

        ([datetimeoffset]$script:Saved[0].LearningUntil).UtcDateTime | Should -BeGreaterThan ([datetime]::UtcNow.AddDays($script:Rules.baseline.learningDays - 1))
    }

    It 'adds to what is already known and drops what was not seen for a long time' {
        $script:Row = [pscustomobject]@{
            Created = '2026-05-01T00:00:00.0000000Z'; LearningUntil = '2026-05-15T00:00:00.0000000Z'
            Data    = (@{
                    IPs       = @{ '203.0.113.5' = @{ FirstSeen = (& $script:Unix 50); LastSeen = (& $script:Unix 10); SignIns = 4 }; '192.0.2.9' = @{ FirstSeen = (& $script:Unix 200); LastSeen = (& $script:Unix 150); SignIns = 2 } }
                    ASNs      = @{ '64500' = @{ FirstSeen = (& $script:Unix 50); LastSeen = (& $script:Unix 10); SignIns = 4 } }
                    Countries = @{ 'FR' = @{ FirstSeen = (& $script:Unix 200); LastSeen = (& $script:Unix 150); SignIns = 2 } }
                } | ConvertTo-Json -Depth 5)
        }
        & $script:Run @((& $script:SignIn '203.0.113.5'), (& $script:SignIn '203.0.113.5' 3))

        $Data = $script:Saved[0].Data | ConvertFrom-Json
        $Data.IPs.'203.0.113.5'.SignIns | Should -Be 6
        $Data.IPs.'203.0.113.5'.FirstSeen | Should -Be (& $script:Unix 50)
        $Data.IPs.PSObject.Properties['192.0.2.9'] | Should -BeNullOrEmpty
        $Data.Countries.PSObject.Properties['FR'] | Should -BeNullOrEmpty
        $script:Saved[0].Created | Should -Be $script:Row.Created
        $script:Saved[0].LearningUntil | Should -Be $script:Row.LearningUntil
    }
}

Describe 'AccountMonitorRules.json' {
    It 'ships every baseline setting as a positive number' {
        foreach ($Name in 'historyDays', 'learningDays', 'retainDays', 'minSignIns') {
            $script:Rules.baseline.$Name | Should -BeGreaterThan 0 -Because "$Name is read by the baseline"
        }
    }
}
