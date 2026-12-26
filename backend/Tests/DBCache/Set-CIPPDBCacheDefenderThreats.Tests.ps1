# Pester tests for the DefenderThreats collector. It merges the Intune Malware export into 60 days of
# detection dates per computer and threat, and writes the ready rows of the Report Builder "Defender
# threats" table. The real Add-CIPPDbItem writes to an in-memory table, so a second run reads exactly
# what the first one stored.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    Add-Type -Path (Join-Path $RepoRoot 'Shared/CIPPSharp/bin/CIPPSharp.dll')
    . (Join-Path $RepoRoot 'Modules/CIPPDB/Public/DBCache/Set-CIPPDBCacheDefenderThreats.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Add-CIPPDbItem.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/ConvertTo-CIPPODataFilterValue.ps1')

    function Get-CIPPTable { param($tablename) @{ Context = $tablename } }
    function Add-CIPPAzDataTableEntity {
        param($Context, $Entity, [switch]$Force)
        foreach ($Item in @($Entity)) { $script:Store["$($Item.PartitionKey)|$($Item.RowKey)"] = [pscustomobject]$Item }
    }
    # Fails the way the real wrapper does: a non-terminating error and no rows
    function Get-CIPPAzDataTableEntity {
        [CmdletBinding()]
        param($Context, $Filter, $Property, [switch]$Stream)
        if ($script:FailRead -and $Filter.Contains($script:FailRead)) { Write-Error 'the table is down'; return }
        if ($script:OverlapAt -and $Property -contains 'RunId' -and $Filter.Contains($script:OverlapAt)) {
            $script:OverlapAt = $null
            Set-CIPPDBCacheDefenderThreats -TenantFilter 'contoso.com' -WaitForExport
        }
        $Tests = [regex]::Matches($Filter, "(PartitionKey|RowKey) (eq|ge|lt) '([^']*)'")
        foreach ($Key in @($script:Store.Keys)) {
            $Entity = $script:Store[$Key]
            $Match = $true
            foreach ($Test in $Tests) {
                $Compared = [string]::CompareOrdinal([string]$Entity.($Test.Groups[1].Value), $Test.Groups[3].Value)
                $Match = $Match -and $(switch ($Test.Groups[2].Value) { 'eq' { $Compared -eq 0 } 'ge' { $Compared -ge 0 } 'lt' { $Compared -lt 0 } })
            }
            if ($Match) { $Entity }
        }
    }
    function Remove-AzDataTableEntity {
        param($Context, $Entity, [switch]$Force)
        foreach ($Item in @($Entity)) { $script:Store.Remove("$($Item.PartitionKey)|$($Item.RowKey)") }
    }
    function Remove-CIPPAzDataTableEntity { param($Context, $Entity, [switch]$Force) }
    function Get-CIPPIntuneReportExportJob { param($TenantFilter, $ReportName) }
    function Get-CIPPIntuneReportExportRows { param($Url) }
    function Get-CippException { param($Exception) @{ NormalizedError = "$Exception" } }
    function Write-LogMessage { param($API, $tenant, $message, $sev, $LogData) }

    $script:Day = { param($Ago) [datetime]::UtcNow.Date.AddDays(-$Ago).ToString('yyyy-MM-dd') }

    # First and Last are days ago: InitialDetectionDateTime (the newest detection) and LastStateChangeDateTime
    function New-Threat {
        param($Device = 'd1', $Threat = '100', $First = 1, $Last = $First, $Count = 1, $State = 6, $Category = 8, $Severity = 5,
            $FirstTime = '09:00:00', $LastTime = '10:00:00')
        $Row = [System.Collections.Generic.Dictionary[string, object]]::new()
        $Row['DeviceId'] = $Device; $Row['DeviceName'] = "PC-$Device"; $Row['MalwareId'] = $Threat; $Row['MalwareName'] = "Trojan:Win32/Test$Threat"
        $Row['MalwareCategory'] = "$Category"; $Row['MalwareCategory_loc'] = 'Cheval de Troie'
        $Row['Severity'] = "$Severity"; $Row['Severity_loc'] = 'Grave'; $Row['State'] = "$State"; $Row['State_loc'] = 'Nettoye'
        $Row['DetectionCount'] = "$Count"
        $Row['InitialDetectionDateTime'] = "$(& $script:Day $First) $FirstTime.0000000"
        $Row['LastStateChangeDateTime'] = "$(& $script:Day $Last) $LastTime.0000000"
        # Never requested, so never stored even if Intune sends them
        $Row['UPN'] = 'someone@contoso.com'; $Row['UserName'] = 'Someone Person'; $Row['UserEmail'] = 'someone@contoso.com'
        $Row['AdditionalInformationUrl'] = 'https://go.microsoft.com/fwlink/?threat'; $Row['FilePath'] = 'C:\Users\someone\secret.docx'
        $Row
    }

    function Add-Computer {
        param($Id, $Protected = $true, $OS = 'Windows', $ReportedAgo = 1)
        $Data = @{
            id = $Id; deviceName = "PC-$Id"; operatingSystem = $OS
            windowsProtectionState = @{ realTimeProtectionEnabled = $Protected; lastReportedDateTime = "$(& $script:Day $ReportedAgo)T08:00:00Z" }
        } | ConvertTo-Json -Compress
        $script:Store["contoso.com|ManagedDeviceProtectionStates-$Id"] = [pscustomobject]@{ PartitionKey = 'contoso.com'; RowKey = "ManagedDeviceProtectionStates-$Id"; Data = $Data }
    }

    # Measured: the days ago on which a computer reported protection on
    function Set-RecordsStart ($Ago, $Measured = @(45)) {
        $script:Store['contoso.com|DefenderThreatSummary-99'] = [pscustomobject]@{ PartitionKey = 'contoso.com'; RowKey = 'DefenderThreatSummary-99'; Data = (@{ id = '99'; recordsStart = (& $script:Day $Ago); measuredDates = @(foreach ($One in $Measured) { & $script:Day $One }) } | ConvertTo-Json -Compress) }
    }

    # As if Intune last listed the record that many days ago
    function Set-LastListed ($Ago, $Id = 'd1_100') {
        $Entity = $script:Store["contoso.com|DefenderThreats-$Id"]
        $Entity.Data = $Entity.Data -replace '"lastListed":"[^"]+"', "`"lastListed`":`"$(& $script:Day $Ago)`""
    }

    function Invoke-Collect {
        param([object[]]$Rows = @())
        $script:Rows = $Rows
        Set-CIPPDBCacheDefenderThreats -TenantFilter 'contoso.com'
    }

    function Get-Stored ($Type) {
        foreach ($Key in @($script:Store.Keys | Sort-Object)) {
            $Entity = $script:Store[$Key]
            if ($Entity.RowKey -like "$Type-*" -and $Entity.RowKey -ne "$Type-Count") { $Entity.Data | ConvertFrom-Json }
        }
    }
    function Get-Record ($Id = 'd1_100') { Get-Stored 'DefenderThreats' | Where-Object id -EQ $Id }
    function Get-Line ($Id) { Get-Stored 'DefenderThreatSummary' | Where-Object id -EQ $Id }
    function Get-Figures ($Id) { $Line = Get-Line $Id; "$($Line.last30) / $($Line.before30) / $($Line.open)" }
    function Get-Dates ($Id = 'd1_100') { @((Get-Record $Id).detectionDates) -join ',' }
}

Describe 'Set-CIPPDBCacheDefenderThreats' {
    BeforeEach {
        $script:Store = @{}
        $script:FailRead = $null
        $script:OverlapAt = $null
        $script:Rows = @()
        Mock Get-CIPPIntuneReportExportJob { [pscustomobject]@{ JobId = [guid]::NewGuid().ToString(); Url = 'https://blob/export.zip'; Row = @{} } }
        Mock Get-CIPPIntuneReportExportRows { $script:Rows }
        Mock Remove-CIPPAzDataTableEntity {}
        Mock Write-LogMessage {}
        Add-Computer 'd1'
        Add-Computer 'd2'
    }

    Context 'which dates count as a detection' {
        # Two test files on one computer, 15 minutes apart, as Intune exported them; moved onto two days
        BeforeAll {
            function New-FirstFile { New-Threat -Category 42 -First 9 -FirstTime '14:25:12' -LastTime '14:26:11' }
            function New-SecondFile { New-Threat -Category 42 -Count 2 -First 2 -FirstTime '14:40:40' -LastTime '14:41:28' }
        }

        It 'adds only the newest detection on first sight, not the later restart, whatever the count' {
            Invoke-Collect (New-Threat -First 9 -Last 7 -Count 4)
            Get-Dates | Should -Be (& $script:Day 9)
        }

        It 'adds the day of a newer InitialDetectionDateTime on a later run' {
            Invoke-Collect (New-FirstFile)
            Invoke-Collect (New-SecondFile)
            Get-Dates | Should -Be "$(& $script:Day 9),$(& $script:Day 2)"
            (Get-Record).detectionCount | Should -Be 2
            Get-Figures '01' | Should -Be '1 / Not recorded yet / 0'
        }

        It 'adds the last change day when the count rose and InitialDetectionDateTime did not move' {
            Set-RecordsStart 100
            Invoke-Collect (New-Threat -First 45)
            Get-Figures '01' | Should -Be '0 / 1 / 0'
            Invoke-Collect (New-Threat -First 45 -Last 1 -Count 2)
            Get-Dates | Should -Be "$(& $script:Day 45),$(& $script:Day 1)"
            (Get-Record).detectionCount | Should -Be 2
            Get-Figures '01' | Should -Be '1 / 1 / 0'
        }

        It 'does not add the last change day when InitialDetectionDateTime moved' {
            Invoke-Collect (New-FirstFile)
            Invoke-Collect (New-Threat -Count 2 -First 5 -Last 1)
            Get-Dates | Should -Be "$(& $script:Day 9),$(& $script:Day 5)"
        }

        It 'adds nothing for a status change alone' {
            Invoke-Collect (New-Threat -First 20 -Count 2 -State 6)
            Invoke-Collect (New-Threat -First 20 -Last 1 -Count 2 -State 7)
            Get-Dates | Should -Be (& $script:Day 20)
        }

        It 'adds no day when a closed record is open again with the same count and date, and shows it open' {
            Invoke-Collect (New-Threat -First 45 -State 6)
            Invoke-Collect (New-Threat -First 45 -Last 1 -State 0)
            Get-Dates | Should -Be (& $script:Day 45)
            Get-Figures '01' | Should -Be '0 / Not recorded yet / 1'
        }

        It 'adds a newer detection even when the count went down, as after Intune purged its history' {
            Invoke-Collect (New-Threat -First 45 -Count 5)
            Invoke-Collect (New-Threat -First 2)
            Get-Dates | Should -Be "$(& $script:Day 45),$(& $script:Day 2)"
        }

        It 'does not show years of history as this month on the first collection' {
            Invoke-Collect @(
                New-Threat -Threat '100' -First 900 -Last 900
                New-Threat -Threat '101' -First 900 -Last 800 -Count 7
                New-Threat -Threat '102' -First 900 -Last 3 -Count 7
            )
            @(Get-Stored 'DefenderThreats').Count | Should -Be 0
            Get-Figures '01' | Should -Be '0 / Not recorded yet / 0'
        }

        It 'does not count a later status change on a years-old threat found more than once' {
            Invoke-Collect (New-Threat -First 900 -Last 800 -Count 7)
            Invoke-Collect (New-Threat -First 900 -Last 1 -Count 7 -State 7)
            @(Get-Stored 'DefenderThreats').Count | Should -Be 0
            Get-Figures '01' | Should -Be '0 / Not recorded yet / 0'
        }

        It 'stores the same history when the same export is read twice' {
            $Row = New-Threat -First 40 -Last 2 -Count 3
            Invoke-Collect $Row
            $Once = $script:Store['contoso.com|DefenderThreats-d1_100'].Data
            Invoke-Collect $Row
            $script:Store['contoso.com|DefenderThreats-d1_100'].Data | Should -BeExactly $Once
        }

        It 'counts a threat once per computer however often the export lists it' {
            Invoke-Collect @((New-Threat -First 6 -Count 4 -Last 4), (New-Threat -First 3), (New-Threat -Device 'd2' -First 3))
            Get-Figures '01' | Should -Be '2 / Not recorded yet / 0'
            Get-Figures '90' | Should -Be '2 / Not recorded yet / 0'
            Get-Dates | Should -Be "$(& $script:Day 6),$(& $script:Day 3)"
            (Get-Record).detectionCount | Should -Be 4
        }
    }

    Context 'what is kept' {
        It 'keeps both periods when a manual sync reads the same export before <_> cleanup' -ForEach 'DefenderThreats-', 'DefenderThreatSummary-' {
            Set-RecordsStart 100
            Invoke-Collect (New-Threat -First 45)
            Mock Get-CIPPIntuneReportExportJob { [pscustomobject]@{ JobId = 'shared-job'; Url = 'https://blob/export.zip'; Row = @{} } }
            $script:OverlapAt = $_
            Invoke-Collect (New-Threat -First 4 -Count 2)

            $script:OverlapAt | Should -BeNullOrEmpty
            Get-Dates | Should -Be "$(& $script:Day 45),$(& $script:Day 4)"
            Get-Figures '01' | Should -Be '1 / 1 / 0'
        }

        It 'keeps an open record open for a week when Intune leaves it out of an export' {
            Invoke-Collect (New-Threat -First 5 -State 0)
            Invoke-Collect @()
            Get-Figures '01' | Should -Be '1 / Not recorded yet / 1'
            Set-LastListed 7
            Invoke-Collect @()
            Get-Figures '01' | Should -Be '1 / Not recorded yet / 1'
            Set-LastListed 8
            Invoke-Collect @()
            Get-Figures '01' | Should -Be '1 / Not recorded yet / 0'
            Get-Dates | Should -Be (& $script:Day 5)
        }

        It 'closes an open record at once when Intune lists it as cleaned' {
            Invoke-Collect (New-Threat -First 5 -State 0)
            Invoke-Collect @()
            Invoke-Collect (New-Threat -First 5 -Last 1 -State 5)
            Get-Figures '01' | Should -Be '1 / Not recorded yet / 0'
        }

        It 'drops an open record without dates once Intune has not listed it for a week' {
            Invoke-Collect (New-Threat -First 200 -State 0)
            Set-LastListed 8
            Invoke-Collect @()
            @(Get-Stored 'DefenderThreats').Count | Should -Be 0
        }

        It 'drops a record once its dates are older than 60 days, unless it is still open' {
            Invoke-Collect @((New-Threat -Threat '100' -First 61), (New-Threat -Threat '101' -First 61 -State 0), (New-Threat -Threat '102' -First 59))
            @(Get-Stored 'DefenderThreats').id | Should -Be @('d1_101', 'd1_102')
            @((Get-Record 'd1_101').detectionDates).Count | Should -Be 0
            Get-Figures '01' | Should -Be '0 / Not recorded yet / 1'
        }

        It 'puts day 30 in the period before' {
            Set-RecordsStart 100
            Invoke-Collect @((New-Threat -Threat '100' -First 29), (New-Threat -Threat '101' -First 30))
            Get-Figures '01' | Should -Be '1 / 1 / 0'
        }

        It 'stores no user, file or address' {
            Invoke-Collect (New-Threat -First 1)
            $Stored = @($script:Store.Values.Data) -join "`n"
            $Stored | Should -Not -Match 'someone|Someone|secret|fwlink|contoso'
            (Get-Record).PSObject.Properties.Name | Sort-Object | Should -Be @('category', 'detectionCount', 'detectionDates', 'deviceId', 'deviceName', 'id', 'initialDetectionDateTime', 'lastListed', 'lastStateChangeDateTime', 'severity', 'state', 'threatId', 'threatName')
        }
    }

    Context 'codes, not words' {
        It 'lists kinds from the codes, the most severe first' {
            Invoke-Collect @(
                New-Threat -Threat '1' -Category 27 -Severity 1
                New-Threat -Threat '2' -Category 8 -Severity 5
                New-Threat -Threat '3' -Category 50 -Severity 5
                New-Threat -Threat '4' -Category 3 -Severity 4
                New-Threat -Threat '5' -Category 42 -Severity 2
            )
            Get-Stored 'DefenderThreatSummary' | Where-Object severity | ForEach-Object { "$($_.id) $($_.what) $($_.severity)" } |
                Should -Be @('10 Ransomware Severe', '11 Trojan Severe', '12 Spyware or password theft High', '13 Virus or worm Moderate', '14 Unwanted software Low')
        }

        It 'shows a code it does not know as Other, still needing attention' {
            Invoke-Collect (New-Threat -Category 999 -Severity 9 -State 42)
            (Get-Line '10').what | Should -Be 'Other threat'
            (Get-Line '10').severity | Should -Be 'Unknown'
            Get-Figures '10' | Should -Be '1 / Not recorded yet / 1'
        }

        It 'keeps a row whose codes came back as words, as Other and open' {
            $Row = New-Threat
            $Row['MalwareCategory'] = 'Trojan'; $Row['Severity'] = 'Severe'; $Row['State'] = 'Cleaned'
            Invoke-Collect $Row
            (Get-Line '10').what | Should -Be 'Other threat'
            Get-Figures '01' | Should -Be '1 / Not recorded yet / 1'
        }

        It 'leaves out attack surface reduction rules' {
            Invoke-Collect (New-Threat -Category 51)
            @(Get-Stored 'DefenderThreats').Count | Should -Be 0
            Get-Figures '01' | Should -Be '0 / Not recorded yet / 0'
        }

        It 'shows a file Defender could not clean yet as still open' {
            Invoke-Collect (New-Threat -Category 42 -Count 3 -State 0 -First 0 -FirstTime '00:00:01' -LastTime '00:00:01')
            Get-Figures '01' | Should -Be '1 / Not recorded yet / 1'
        }

        It 'shows the threats allowed now on their own row, whenever they were found' {
            Invoke-Collect @((New-Threat -Threat '1' -State 9), (New-Threat -Threat '2' -State 6), (New-Threat -Threat '3' -State 9 -First 300))
            (Get-Line '80').what | Should -Be 'Allowed threats (not counted as open)'
            Get-Figures '80' | Should -Be ' /  / 2'
            Get-Figures '01' | Should -Be '2 / Not recorded yet / 0'
        }

        It 'does not rewrite either period when a threat is allowed and later quarantined' {
            Set-RecordsStart 100
            Invoke-Collect (New-Threat -First 45)
            Invoke-Collect (New-Threat -First 4 -Count 2 -State 9)
            Get-Figures '01' | Should -Be '1 / 1 / 0'
            Get-Figures '80' | Should -Be ' /  / 1'
            Invoke-Collect (New-Threat -First 4 -Last 1 -Count 2 -State 6)
            Get-Figures '01' | Should -Be '1 / 1 / 0'
            Get-Line '80' | Should -BeNullOrEmpty
        }

        It 'has no allowed row when nothing was allowed' {
            Invoke-Collect (New-Threat)
            Get-Line '80' | Should -BeNullOrEmpty
        }
    }

    Context 'never a zero CIPP cannot vouch for' {
        It 'reports zero when protected computers have no threat' {
            Set-RecordsStart 100
            Invoke-Collect @()
            Get-Figures '01' | Should -Be '0 / 0 / 0'
            Get-Figures '90' | Should -Be '0 / 0 / 0'
            (Get-Line '95').what | Should -Be 'Defender real-time protection on: 2 of 2 computers'
        }

        It 'says not measured when no computer reports protection on' {
            $script:Store = @{}
            Add-Computer 'd1' -Protected $false
            Add-Computer 'd2' -ReportedAgo 45
            Set-RecordsStart 100 -Measured @()
            Invoke-Collect @()
            Get-Figures '01' | Should -Be 'Not measured / Not measured / Not measured'
            Get-Figures '90' | Should -Be 'Not measured / Not measured / Not measured'
            (Get-Line '95').what | Should -Be 'Defender real-time protection on: 0 of 2 computers'
        }

        It 'says not measured rather than zero beside an older threat once protection is off' {
            $script:Store = @{}
            Add-Computer 'd1' -Protected $false
            Set-RecordsStart 100
            Invoke-Collect (New-Threat -First 45)
            Get-Figures '01' | Should -Be 'Not measured / 1 / Not measured'
        }

        It 'does not claim a zero for a period in which no computer was protected' {
            Set-RecordsStart 100 -Measured @()
            Invoke-Collect @()
            Get-Figures '01' | Should -Be '0 / Not measured / 0'
            Get-Figures '90' | Should -Be '0 / Not measured / 0'
        }

        It 'keeps the zero of a measured period after protection was switched off' {
            $script:Store = @{}
            Add-Computer 'd1' -Protected $false
            Set-RecordsStart 100
            Invoke-Collect @()
            Get-Figures '01' | Should -Be 'Not measured / 0 / Not measured'
        }

        It 'remembers 60 days of days with a protection report, once each' {
            Add-Computer 'd3' -ReportedAgo 4
            Set-RecordsStart 100 -Measured @(60, 59, 1)
            Invoke-Collect @()
            Invoke-Collect @()
            (Get-Line '99').measuredDates -join ',' | Should -Be "$(& $script:Day 59),$(& $script:Day 4),$(& $script:Day 1)"
        }

        It 'counts the day a computer reported, not every night its last report is still there' {
            $script:Store = @{}
            Add-Computer 'd1' -ReportedAgo 29
            Set-RecordsStart 100 -Measured @()
            Invoke-Collect @()
            (Get-Line '99').measuredDates -join ',' | Should -Be (& $script:Day 29)
            Get-Figures '01' | Should -Be '0 / Not measured / 0'
        }

        It 'keeps a day measured in the morning when protection is off by the evening' {
            Invoke-Collect @()
            Add-Computer 'd1' -Protected $false
            Add-Computer 'd2' -Protected $false
            Invoke-Collect @()
            (Get-Line '99').measuredDates -join ',' | Should -Be (& $script:Day 1)
            (Get-Line '01').last30 | Should -Be 'Not measured'
        }

        It 'says not measured when no Windows computer reports at all' {
            $script:Store = @{}
            Add-Computer 'p1' -OS 'iOS'
            Invoke-Collect @()
            Get-Figures '01' | Should -Be 'Not measured / Not recorded yet / Not measured'
            (Get-Line '95').what | Should -Be 'Defender real-time protection: not reported'
        }

        It 'counts protected computers among the Windows ones' {
            Add-Computer 'd3' -Protected $false
            Add-Computer 'm1' -OS 'macOS'
            Invoke-Collect @()
            (Get-Line '95').what | Should -Be 'Defender real-time protection on: 2 of 3 computers'
        }

        It 'does not compare with the period before until records are 60 days old' {
            Set-RecordsStart 59
            Invoke-Collect (New-Threat -First 45)
            (Get-Line '01').before30 | Should -Be 'Not recorded yet'
            Get-Line '10' | Should -BeNullOrEmpty
            Set-RecordsStart 60
            Invoke-Collect (New-Threat -First 45)
            (Get-Line '01').before30 | Should -Be 1
            (Get-Line '10').before30 | Should -Be 1
        }

        It 'carries the day records began from run to run, and prints the period' {
            Invoke-Collect @()
            (Get-Line '99').recordsStart | Should -Be (& $script:Day 0)
            Set-RecordsStart 70
            Invoke-Collect @()
            Invoke-Collect @()
            (Get-Line '99').recordsStart | Should -Be (& $script:Day 70)
            $Invariant = [cultureinfo]::InvariantCulture
            $Today = [datetime]::UtcNow.Date
            (Get-Line '99').what | Should -Be "Records from $($Today.AddDays(-70).ToString('d MMM yyyy', $Invariant)) to $($Today.ToString('d MMM yyyy', $Invariant))"
            (Get-Line '01').what | Should -Be "Threats found (30 days to $($Today.ToString('d MMM yyyy', $Invariant)))"
        }
    }

    Context 'when a read fails or the export is not ready' {
        BeforeEach {
            Invoke-Collect (New-Threat -First 5)
            $script:Before = $script:Store.Values.Data | Sort-Object
            $script:Rows = @()
        }

        It 'writes nothing while the export is not ready' {
            Mock Get-CIPPIntuneReportExportJob {}
            Set-CIPPDBCacheDefenderThreats -TenantFilter 'contoso.com'
            Should -Invoke Get-CIPPIntuneReportExportRows -Times 1 -Exactly
            $script:Store.Values.Data | Sort-Object | Should -Be $script:Before
        }

        It 'throws and writes nothing when it cannot read <Name>, and drops the job' -ForEach @(
            @{ Name = 'the history'; Filter = "'DefenderThreats-'" }
            @{ Name = 'the day records began'; Filter = "'DefenderThreatSummary-99'" }
            @{ Name = 'the protection states'; Filter = "'ManagedDeviceProtectionStates-'" }
        ) {
            # A worker carries on after a failed table read unless the caller says otherwise; the test runner stops
            $ErrorActionPreference = 'Continue'
            $script:FailRead = $Filter
            { Set-CIPPDBCacheDefenderThreats -TenantFilter 'contoso.com' } | Should -Throw '*the table is down*'
            $script:Store.Values.Data | Sort-Object | Should -Be $script:Before
            Should -Invoke Remove-CIPPAzDataTableEntity -Times 2 -Exactly
            Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Error' }
        }

        It 'throws and writes nothing when the download fails part way' {
            Mock Get-CIPPIntuneReportExportRows { New-Threat -First 1; throw 'connection reset' }
            { Set-CIPPDBCacheDefenderThreats -TenantFilter 'contoso.com' } | Should -Throw '*connection reset*'
            $script:Store.Values.Data | Sort-Object | Should -Be $script:Before
        }
    }

    Context 'on-demand sync' {
        BeforeEach { Mock Start-Sleep {} }

        It 'keeps the nightly history and protection coverage when the sync names the tenant by ID' {
            . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/GraphHelper/Get-Tenants.ps1')
            Mock Get-Tenants { [pscustomobject]@{ defaultDomainName = 'contoso.com' } }
            Set-RecordsStart 100
            Invoke-Collect (New-Threat -First 45)
            $script:Rows = @()

            Set-CIPPDBCacheDefenderThreats -TenantFilter '11111111-1111-1111-1111-111111111111' -WaitForExport

            Get-Dates | Should -Be (& $script:Day 45)
            Get-Figures '01' | Should -Be '0 / 1 / 0'
            (Get-Line '99').recordsStart | Should -Be (& $script:Day 100)
        }

        It 'waits for the export and reads it in the same run' {
            $script:Polls = 0
            Mock Get-CIPPIntuneReportExportJob {
                $script:Polls++
                if ($script:Polls -gt 1) { [pscustomobject]@{ JobId = 'job-1'; Url = 'https://blob/export.zip'; Row = @{} } }
            }
            $script:Rows = @(New-Threat)
            Set-CIPPDBCacheDefenderThreats -TenantFilter 'contoso.com' -WaitForExport -PollSeconds 0
            @(Get-Stored 'DefenderThreats').Count | Should -Be 1
        }

        It 'fails the sync at the deadline' {
            Mock Get-CIPPIntuneReportExportJob {}
            { Set-CIPPDBCacheDefenderThreats -TenantFilter 'contoso.com' -WaitForExport -WaitSeconds 0 } | Should -Throw '*had not finished the export*'
        }
    }
}

Describe 'DefenderThreats registration' {
    It 'runs last in the nightly Intune group, after the protection states it reads' {
        . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Get-CIPPDBCacheSchedule.ps1')
        (Get-CIPPDBCacheSchedule).Intune.Types[-1] | Should -Be 'DefenderThreats'
    }

    It 'registers both types in <_>' -ForEach 'Config/CIPPDBCacheTypes.json', '../frontend/src/data/CIPPDBCacheTypes.json' {
        $Types = Get-Content (Join-Path $RepoRoot $_) -Raw | ConvertFrom-Json
        @($Types.type) | Should -Contain 'DefenderThreats'
        $Types.Where({ $_.type -eq 'DefenderThreatSummary' }).collectedBy | Should -Be 'DefenderThreats'
    }

    It 'lists both types under Intune on the cache page' {
        $Categories = Get-Content (Join-Path $RepoRoot '../frontend/src/utils/cippdb-cache-categories.js') -Raw
        $Intune = [regex]::Match($Categories, '(?s)\bIntune: \[(.*?)\]').Groups[1].Value
        $Intune | Should -Match '"DefenderThreats"'
        $Intune | Should -Match '"DefenderThreatSummary"'
    }
}
