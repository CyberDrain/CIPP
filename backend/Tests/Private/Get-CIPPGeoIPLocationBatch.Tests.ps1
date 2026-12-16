BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    function Get-CIPPTable { param($TableName) @{ TableName = $TableName } }
    function Get-CIPPAzDataTableEntity { param($TableName, $Filter) }
    function Add-CIPPAzDataTableEntity { param($TableName, $Entity, [switch]$Force) }
    function Add-AzDataTableEntity { param($TableName, $Entity, [switch]$Force) }
    function Invoke-CIPPRestMethod { param($Uri, $Method, $Body, $ContentType, $TimeoutSec) }
    function Write-LogMessage { param($API, $message, $sev) }
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Get-CIPPGeoIPLocationBatch.ps1')
}

Describe 'Get-CIPPGeoIPLocationBatch' {
    BeforeEach {
        [System.AppDomain]::CurrentDomain.SetData('CIPP.GeoIpMemo', $null)
        $script:Written = $null
        Mock Add-CIPPAzDataTableEntity { $script:Written = $Entity }
        Mock Add-AzDataTableEntity { }
    }

    It 'keeps the registered owner when no network announces the range, and caches it' {
        Mock Get-CIPPAzDataTableEntity { }
        Mock Invoke-CIPPRestMethod { @([pscustomobject]@{ query = '2603:10a6:102:488::5'; status = 'success'; countryCode = 'CA'; city = 'Toronto'; hosting = $true; proxy = $false; asname = ''; org = 'Microsoft Corporation'; isp = 'Microsoft Corporation' }) }
        $Geo = Get-CIPPGeoIPLocationBatch -IPs @('2603:10a6:102:488::5')
        $Geo['2603:10a6:102:488::5'].ASName | Should -Be 'Unknown'
        $Geo['2603:10a6:102:488::5'].Org | Should -Be 'Microsoft Corporation'
        @($script:Written)[0].Org | Should -Be 'Microsoft Corporation'
    }

    It 're-reads a cached row with no network name from before the owner was kept, but not one with it' {
        Mock Get-CIPPAzDataTableEntity { [pscustomobject]@{ CountryOrRegion = 'CA'; City = 'Toronto'; Proxy = 'False'; Hosting = 'True'; ASName = 'Unknown' } }
        Mock Invoke-CIPPRestMethod { @([pscustomobject]@{ query = '2603:10a6:102:488::5'; status = 'success'; countryCode = 'CA'; city = 'Toronto'; asname = ''; org = 'Microsoft Corporation' }) }
        (Get-CIPPGeoIPLocationBatch -IPs @('2603:10a6:102:488::5'))['2603:10a6:102:488::5'].Org | Should -Be 'Microsoft Corporation'
        Should -Invoke Invoke-CIPPRestMethod -Times 1 -Exactly

        [System.AppDomain]::CurrentDomain.SetData('CIPP.GeoIpMemo', $null)
        Mock Get-CIPPAzDataTableEntity { [pscustomobject]@{ CountryOrRegion = 'CA'; City = 'Toronto'; Proxy = 'False'; Hosting = 'True'; ASName = 'Unknown'; Org = 'Microsoft Corporation'; Country = 'Canada' } }
        (Get-CIPPGeoIPLocationBatch -IPs @('2603:10a6:102:488::5'))['2603:10a6:102:488::5'].Org | Should -Be 'Microsoft Corporation'
        Should -Invoke Invoke-CIPPRestMethod -Times 1 -Exactly -Because 'the second row is a cache hit'
    }

    It 'returns and caches every field of the lookup result' {
        Mock Get-CIPPAzDataTableEntity { }
        Mock Invoke-CIPPRestMethod { @([pscustomobject]@{ as = 'AS50266 Odido Netherlands B.V.'; asname = 'Odido'; city = 'Rotterdam'; country = 'The Netherlands'; countryCode = 'NL'; hosting = $false; isp = 'TMONL'; lat = 51.9486; lon = 4.5588; mobile = $false; org = ''; proxy = $false; query = '31.20.120.200'; region = 'ZH'; regionName = 'South Holland'; status = 'success'; timezone = 'Europe/Amsterdam'; zip = '3067' }) }
        $Loc = (Get-CIPPGeoIPLocationBatch -IPs @('31.20.120.200'))['31.20.120.200']
        $Row = @($script:Written)[0]
        foreach ($Target in $Loc, $Row) {
            $Target.Country | Should -Be 'The Netherlands'
            $Target.Region | Should -Be 'ZH'
            $Target.RegionName | Should -Be 'South Holland'
            $Target.Zip | Should -Be '3067'
            $Target.Lat | Should -Be 51.9486
            $Target.Lon | Should -Be 4.5588
            $Target.Timezone | Should -Be 'Europe/Amsterdam'
            $Target.ISP | Should -Be 'TMONL'
            $Target.AS | Should -Be 'AS50266 Odido Netherlands B.V.'
            "$($Target.Mobile)" | Should -Be 'False'
        }
        $Loc.Org | Should -Be 'TMONL'
    }

    It 'looks up a cached row again when it was saved before the extra fields were kept' {
        Mock Get-CIPPAzDataTableEntity { [pscustomobject]@{ CountryOrRegion = 'NL'; City = 'Rotterdam'; Proxy = 'False'; Hosting = 'False'; ASName = 'Odido'; Org = 'TMONL' } }
        Mock Invoke-CIPPRestMethod { @([pscustomobject]@{ query = '31.20.120.200'; status = 'success'; country = 'The Netherlands'; countryCode = 'NL'; city = 'Rotterdam'; asname = 'Odido'; isp = 'TMONL'; timezone = 'Europe/Amsterdam' }) }
        (Get-CIPPGeoIPLocationBatch -IPs @('31.20.120.200'))['31.20.120.200'].Timezone | Should -Be 'Europe/Amsterdam'
        Should -Invoke Invoke-CIPPRestMethod -Times 1 -Exactly
    }

    It 'answers a repeat from the memo with the same location and no table read' {
        Mock Get-CIPPAzDataTableEntity { [pscustomobject]@{ CountryOrRegion = 'NL'; City = 'Amsterdam'; Proxy = 'False'; Hosting = 'True'; ASName = 'AS1 Example'; Org = 'Example BV'; Country = 'The Netherlands' } }
        $First = (Get-CIPPGeoIPLocationBatch -IPs @('20.1.2.3'))['20.1.2.3']
        $Second = (Get-CIPPGeoIPLocationBatch -IPs @('20.1.2.3'))['20.1.2.3']
        Should -Invoke Get-CIPPAzDataTableEntity -Times 1 -Exactly
        ($Second | ConvertTo-Json -Compress) | Should -Be ($First | ConvertTo-Json -Compress)
        $Second.Org | Should -Be 'Example BV'
    }

    It 'shares one memo across workers, so a recycled worker still hits it' {
        Mock Get-CIPPAzDataTableEntity { [pscustomobject]@{ CountryOrRegion = 'NL'; City = 'Amsterdam'; Proxy = 'False'; Hosting = 'True'; ASName = 'AS1 Example'; Org = 'Example BV'; Country = 'The Netherlands' } }
        $null = Get-CIPPGeoIPLocationBatch -IPs @('20.1.2.3')
        $Path = (Get-Command Get-CIPPGeoIPLocationBatch).ScriptBlock.File
        $Worker = New-Module -Name GeoWorker -ScriptBlock {
            param($Path)
            $script:Reads = 0
            function Get-CIPPTable { param($TableName) @{ TableName = $TableName } }
            function Get-CIPPAzDataTableEntity { param($TableName, $Filter) $script:Reads++ }
            . $Path
            Export-ModuleMember -Function Get-CIPPGeoIPLocationBatch
        } -ArgumentList $Path
        $Again = & $Worker { Get-CIPPGeoIPLocationBatch -IPs @('20.1.2.3') }
        $Again['20.1.2.3'].Org | Should -Be 'Example BV'
        (& $Worker { $script:Reads }) | Should -Be 0 -Because 'the second worker reads the shared memo'
    }

    It 'never holds more than 5000 addresses, drops expired ones first and clears a memo still full' {
        Mock Get-CIPPAzDataTableEntity { [pscustomobject]@{ CountryOrRegion = 'NL'; City = 'Amsterdam'; Proxy = 'False'; Hosting = 'True'; ASName = 'AS1 Example'; Org = 'Example BV'; Country = 'The Netherlands' } }
        $IPs = foreach ($i in 1..5100) { '20.1.{0}.{1}' -f [math]::Floor($i / 250), ($i % 250 + 1) }
        $Geo = Get-CIPPGeoIPLocationBatch -IPs $IPs
        $Memo = [System.AppDomain]::CurrentDomain.GetData('CIPP.GeoIpMemo')
        $Geo.Count | Should -Be $IPs.Count -Because 'the cap bounds the memo, not the answer'
        $Memo.Count | Should -Be 5000

        foreach ($Key in @($Memo.Keys)[0..99]) { $Memo[$Key][0] = [datetime]::UtcNow.AddMinutes(-1) }
        $null = Get-CIPPGeoIPLocationBatch -IPs @('30.0.0.1')
        $Memo.Count | Should -Be 4901 -Because '100 expired entries were swept and the new address added'

        foreach ($i in 1..99) { $Memo["40.0.0.$i"] = [object[]]@([datetime]::UtcNow.AddMinutes(30), [pscustomobject]@{ CountryOrRegion = 'NL' }) }
        $null = Get-CIPPGeoIPLocationBatch -IPs @('30.0.0.2')
        $Memo.Count | Should -Be 1 -Because 'a memo full of live entries is cleared'
    }
}
