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

    It 'returns the same fields and types from the memo as from the table row' {
        Mock Get-CIPPAzDataTableEntity { [pscustomobject]@{ CountryOrRegion = 'NL'; City = 'Rotterdam'; Proxy = 'False'; Hosting = 'True'; ASName = 'AS1 Example'; Org = 'Example BV'; Country = 'The Netherlands'; Region = 'ZH'; RegionName = 'South Holland'; Zip = '3067'; Lat = 51.9486; Lon = 4.5588; Timezone = 'Europe/Amsterdam'; ISP = 'Example ISP'; AS = 'AS1 Example'; Mobile = 'False' } }
        $First = (Get-CIPPGeoIPLocationBatch -IPs @('20.1.2.3'))['20.1.2.3']
        $Second = (Get-CIPPGeoIPLocationBatch -IPs @('20.1.2.3'))['20.1.2.3']
        Should -Invoke Get-CIPPAzDataTableEntity -Times 1 -Exactly
        ($Second | ConvertTo-Json -Compress) | Should -Be ($First | ConvertTo-Json -Compress)
        $Second.Lat | Should -BeOfType ([double])
        $Second.Lat | Should -Be 51.9486
        $Second.Zip | Should -Be '3067'
    }

    It 'reads the table again for an expired memo entry' {
        Mock Get-CIPPAzDataTableEntity { [pscustomobject]@{ CountryOrRegion = 'NL'; City = 'Amsterdam'; Proxy = 'False'; Hosting = 'True'; ASName = 'AS1 Example'; Org = 'Example BV'; Country = 'The Netherlands' } }
        $null = Get-CIPPGeoIPLocationBatch -IPs @('20.1.2.3')
        $Memo = [System.AppDomain]::CurrentDomain.GetData('CIPP.GeoIpMemo')
        $Memo['20.1.2.3'] = '{0:D19}' -f [datetime]::UtcNow.AddMinutes(-1).Ticks + $Memo['20.1.2.3'].Substring(19)
        $null = Get-CIPPGeoIPLocationBatch -IPs @('20.1.2.3')
        Should -Invoke Get-CIPPAzDataTableEntity -Times 2 -Exactly
    }

    It 'never holds more than 50000 addresses and drops an eighth of a full memo' {
        Mock Get-CIPPAzDataTableEntity { [pscustomobject]@{ CountryOrRegion = 'NL'; City = 'Amsterdam'; Proxy = 'False'; Hosting = 'True'; ASName = 'AS1 Example'; Org = 'Example BV'; Country = 'The Netherlands' } }
        $null = Get-CIPPGeoIPLocationBatch -IPs @('20.1.2.3')
        $Memo = [System.AppDomain]::CurrentDomain.GetData('CIPP.GeoIpMemo')
        $Value = $Memo['20.1.2.3']
        foreach ($i in 1..49999) { $Memo['40.{0}.{1}.{2}' -f ([math]::Floor($i / 62500)), (([math]::Floor($i / 250)) % 250), ($i % 250)] = $Value }
        $Memo.Count | Should -Be 50000
        $Geo = Get-CIPPGeoIPLocationBatch -IPs @('30.0.0.1')
        $Geo.Count | Should -Be 1
        $Memo.Count | Should -Be (50000 - 6250 + 1) -Because 'an eighth is dropped and the new address added'
    }
}
