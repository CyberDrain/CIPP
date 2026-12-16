BeforeAll {
    $BackendRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    Add-Type -Path (Join-Path $BackendRoot 'Shared/CIPPSharp/bin/CIPPSharp.dll')
    $script:OriginalRoot = $env:CIPPRootPath
    $env:CIPPRootPath = $BackendRoot
    $script:Rules = Get-Content -Raw (Join-Path $BackendRoot 'Config/AccountMonitorRules.json') | ConvertFrom-Json
    . (Join-Path $BackendRoot 'Modules/CIPPCore/Public/AccountMonitor/Set-CIPPAccountMonitorBaseline.ps1')

    function Get-CIPPTable { param($TableName) @{ Name = $TableName } }
    function Add-CIPPAzDataTableEntity { param($Name, $Entity, [switch]$Force) }
    function Get-CIPPTenantCapabilities { param($TenantFilter) }
    function Get-CIPPBecSignInBaseline { param($TenantFilter, $UserId, $StartDate, $EndDate) }

    $script:User = '11111111-1111-1111-1111-111111111111'
    $script:SignIn = {
        param($IP, $MinutesAgo = 1, $Success = $true, $UserId = $script:User)
        [pscustomobject]@{ UserId = $UserId; IP = $IP; Time = [datetimeoffset]::UtcNow.AddMinutes(-$MinutesAgo).ToUnixTimeSeconds(); Success = $Success }
    }
    $script:Geo = @{ '203.0.113.5' = [pscustomobject]@{ AS = 'AS64500 Example Net'; CountryOrRegion = 'NL' } }
    $script:Run = {
        param($SignIns)
        $Rows = @{}
        if ($script:Row) { $Rows[$script:User] = $script:Row }
        Set-CIPPAccountMonitorBaseline -TenantFilter 'contoso.com' -CustomerId 'g1' -SignIns $SignIns -Rows $Rows -Geo $script:Geo -Config $script:Rules.baseline
    }
    $script:Day = [datetime]::UtcNow.Date
    $script:Stamp = { param($DaysAgo) $script:Day.AddDays(-$DaysAgo).ToString('yyyy-MM-ddTHH:mm:ssZ') }
    $script:Unix = { param($DaysAgo) ([datetimeoffset]$script:Day.AddDays(-$DaysAgo)).ToUnixTimeSeconds() }
}

AfterAll {
    $env:CIPPRootPath = $script:OriginalRoot
}

Describe 'Set-CIPPAccountMonitorBaseline' {
    BeforeEach {
        $script:Saved = $null
        $script:Row = $null
        $script:Premium = $false
        Mock Add-CIPPAzDataTableEntity { $script:Saved = @($Entity) }
        Mock Get-CIPPTenantCapabilities { [pscustomobject]@{ AAD_PREMIUM = $script:Premium } }
        Mock Get-CIPPBecSignInBaseline { [pscustomobject]@{ Error = $null; Data = [pscustomobject]@{ IPs = @() } } }
    }

    It 'records the IP, network and country of a successful sign-in under the customerId' {
        & $script:Run @(& $script:SignIn '203.0.113.5')

        $script:Saved.Count | Should -Be 1
        $script:Saved[0].PartitionKey | Should -Be 'g1'
        $script:Saved[0].RowKey | Should -Be $script:User
        $Data = $script:Saved[0].Data | ConvertFrom-Json
        $Data.IPs.'203.0.113.5'.SignIns | Should -Be 1
        $Data.ASNs.'64500'.SignIns | Should -Be 1
        $Data.Countries.NL.FirstSeen | Should -Be $Data.Countries.NL.LastSeen
    }

    It 'ignores failed sign-ins' {
        & $script:Run @(& $script:SignIn '203.0.113.5' 1 $false)

        Should -Invoke Add-CIPPAzDataTableEntity -Times 0 -Exactly
    }

    It 'starts a learning period for a new user in a tenant without a sign-in log' {
        & $script:Run @(& $script:SignIn '203.0.113.5')

        $script:Saved[0].Backfilled | Should -BeFalse
        ([datetimeoffset]$script:Saved[0].LearningUntil).UtcDateTime | Should -BeGreaterThan ([datetime]::UtcNow.AddDays(13))
        Should -Invoke Get-CIPPBecSignInBaseline -Times 0 -Exactly
    }

    It 'reads the sign-in log history once and ends the learning period where the tenant has one' {
        $script:Premium = $true
        Mock Get-CIPPBecSignInBaseline {
            [pscustomobject]@{ Error = $null; Data = [pscustomobject]@{ IPs = @(
                        [pscustomobject]@{ IP = '198.51.100.7'; SignIns = 12; FirstSeen = (& $script:Stamp 20); LastSeen = (& $script:Stamp 2); ASN = '64501'; Country = 'DE' }
                    ) } }
        }
        & $script:Run @(& $script:SignIn '203.0.113.5')

        $script:Saved[0].Backfilled | Should -BeTrue
        ([datetimeoffset]$script:Saved[0].LearningUntil).UtcDateTime | Should -BeLessThan ([datetime]::UtcNow.AddMinutes(1))
        $Data = $script:Saved[0].Data | ConvertFrom-Json
        $Data.IPs.'198.51.100.7'.SignIns | Should -Be 12
        $Data.Countries.DE.FirstSeen | Should -Be (& $script:Unix 20)
        $Data.Countries.DE.LastSeen | Should -Be (& $script:Unix 2)
        @($Data.Countries.PSObject.Properties.Name) | Sort-Object | Should -Be @('DE', 'NL')

        $script:Row = [pscustomobject]$script:Saved[0]
        & $script:Run @(& $script:SignIn '203.0.113.5')
        Should -Invoke Get-CIPPBecSignInBaseline -Times 1 -Exactly
    }

    It 'keeps the learning period when the history could not be read' {
        $script:Premium = $true
        Mock Get-CIPPBecSignInBaseline { [pscustomobject]@{ Error = 'Interactive sign-ins: throttled'; Data = $null } }
        & $script:Run @(& $script:SignIn '203.0.113.5')

        $script:Saved[0].Backfilled | Should -BeFalse
        ([datetimeoffset]$script:Saved[0].LearningUntil).UtcDateTime | Should -BeGreaterThan ([datetime]::UtcNow.AddDays(13))
    }

    It 'reads the history of only so many users per call' {
        $script:Premium = $true
        $Limit = $script:Rules.baseline.backfillsPerPoll
        $Records = foreach ($N in 1..($Limit + 3)) { & $script:SignIn '203.0.113.5' 1 $true ('{0:d8}-1111-1111-1111-111111111111' -f $N) }
        & $script:Run @($Records)

        Should -Invoke Get-CIPPBecSignInBaseline -Times $Limit -Exactly
        $script:Saved.Count | Should -Be ($Limit + 3)
        @($script:Saved).Where({ -not $_.Backfilled }).Count | Should -Be 3
    }

    It 'adds to what is already known and drops what was not seen for a long time' {
        $script:Row = [pscustomobject]@{
            Created = '2026-05-01T00:00:00.0000000Z'; LearningUntil = '2026-05-15T00:00:00.0000000Z'; Backfilled = $false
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
        $Data.IPs.'203.0.113.5'.LastSeen | Should -BeGreaterThan ([datetimeoffset]::UtcNow.AddMinutes(-2).ToUnixTimeSeconds())
        $Data.IPs.PSObject.Properties['192.0.2.9'] | Should -BeNullOrEmpty
        $Data.Countries.PSObject.Properties['FR'] | Should -BeNullOrEmpty
        $script:Saved[0].Created | Should -Be $script:Row.Created
        $script:Saved[0].LearningUntil | Should -Be $script:Row.LearningUntil
    }
}

Describe 'AccountMonitorRules.json' {
    It 'ships every baseline setting as a positive number' {
        $Baseline = $script:Rules.baseline
        foreach ($Name in 'backfillDays', 'learningDays', 'retainDays', 'backfillsPerPoll', 'minSignIns') {
            $Baseline.$Name | Should -BeGreaterThan 0 -Because "$Name is read by the baseline"
        }
    }
}
