# The 15-minute flush saves AzBobbyTables' request counts as one row per table and the day's file CIPP Monitor reads.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    Add-Type -Path (Join-Path $RepoRoot 'Shared/CIPPSharp/bin/CIPPSharp.dll')
    # Same stand-in as Invoke-ListContainerLogs.Tests.ps1: the first file to load defines the type for the run.
    if (-not ('Craft.Services.LogBridge' -as [type])) {
        Add-Type -TypeDefinition @'
namespace Craft.Services {
    public static class LogBridge {
        public static string Directory = "";
        public static string Regex;
        public static string Search;
        public static string Level;
        public static string[] Lines = new string[0];
        public static string GetLogDirectory() { return Directory; }
        static string[] Cut(int tail, bool newest) {
            var lines = (string[])Lines.Clone();
            if (newest) System.Array.Reverse(lines);
            if (tail <= 0 || tail >= lines.Length) return lines;
            return newest ? lines[..tail] : lines[^tail..];
        }
        public static string[] ReadLog(int tail, string level, string search, string file, System.DateTime? from, System.DateTime? to, string exclude, string regex, bool newest) {
            Level = level; Search = search; Regex = regex; return Cut(tail, newest);
        }
        public static string[] SearchAllFiles(string search, string level, System.DateTime? from, System.DateTime? to, int tail, string exclude, string regex, bool newest) {
            Level = level; Search = search; Regex = regex; return Cut(tail, newest);
        }
    }
}
'@
    }
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Entrypoints/Timer Functions/Start-TableStatisticsFlush.ps1')

    function Get-AzDataTableStatistic { param([switch]$Reset) }
    function Get-CIPPTable { param($TableName) @{ Context = $TableName } }
    function Add-CIPPAzDataTableEntity { param($Context, $Entity, [switch]$Force) }
    function Write-LogMessage { param($API, $message, $sev, $LogData) }
    function Get-CippException { param($Exception) @{ NormalizedError = "$Exception" } }

    function New-Stat {
        param($Table, $Method, $Requests, $Sent = 0, $Received = 0, $Errors = 0, $Throttled = 0, $ErrorCodes = @{})
        $Codes = [System.Collections.Generic.Dictionary[string, long]]::new()
        foreach ($Code in $ErrorCodes.Keys) { $Codes[$Code] = $ErrorCodes[$Code] }
        [pscustomobject]@{ Table = $Table; Method = $Method; Requests = [long]$Requests; BytesSent = [long]$Sent; BytesReceived = [long]$Received; Errors = [long]$Errors; Throttled = [long]$Throttled; ErrorCodes = $Codes }
    }
}

Describe 'Start-TableStatisticsFlush' {
    BeforeEach {
        $script:LogDir = Join-Path ([System.IO.Path]::GetTempPath()) ('tablestats-' + [guid]::NewGuid().ToString('N'))
        $null = New-Item -ItemType Directory -Path $script:LogDir
        [Craft.Services.LogBridge]::Directory = $script:LogDir
        $script:Saved = [System.Collections.Generic.List[object]]::new()
        Mock Add-CIPPAzDataTableEntity { foreach ($E in $Entity) { $script:Saved.Add($E) } }
        Mock Write-LogMessage {}
        $script:At = [DateTime]::UtcNow.AddMinutes(-5)
        $script:FilePath = Join-Path $script:LogDir ('table-stats-{0}.json' -f $script:At.ToString('yyyyMMdd'))
    }

    AfterEach {
        Remove-Item -Path $script:LogDir -Recurse -Force -ErrorAction SilentlyContinue
    }

    It 'saves nothing when nothing was counted' {
        Mock Get-AzDataTableStatistic { }
        Start-TableStatisticsFlush
        Should -Invoke Add-CIPPAzDataTableEntity -Times 0
    }

    It 'saves one row per table with totals and the per-method counts' {
        Mock Get-AzDataTableStatistic {
            New-Stat -Table 'CippLogs' -Method 'BATCH' -Requests 2 -Sent 1000 -Received 10
            New-Stat -Table 'CippLogs' -Method 'GET' -Requests 5 -Received 4000 -Errors 1 -Throttled 1
            New-Stat -Table 'Config' -Method 'GET' -Requests 1 -Received 50
        }
        Start-TableStatisticsFlush

        Should -Invoke Get-AzDataTableStatistic -ParameterFilter { $Reset } -Times 1
        $script:Saved.Count | Should -Be 2
        $Logs = $script:Saved | Where-Object { $_.Table -eq 'CippLogs' }
        $Logs.PartitionKey | Should -Be $script:At.ToString('yyyyMMdd')
        $Logs.RowKey | Should -Be ('{0:D2}{1:D2}-CippLogs' -f $script:At.Hour, ($script:At.Minute - $script:At.Minute % 15))
        $Logs.Minute | Should -Be ($script:At.Minute - $script:At.Minute % 15)
        $Logs.Requests | Should -Be 7
        $Logs.BytesSent | Should -Be 1000
        $Logs.BytesReceived | Should -Be 4010
        $Logs.Errors | Should -Be 1
        $Logs.Throttled | Should -Be 1
        @([CIPP.CippJson]::ConvertFromJson($Logs.Methods)).Count | Should -Be 2
    }

    It 'writes the day file and adds a second run in the same 15 minutes to it' {
        Mock Get-AzDataTableStatistic { New-Stat -Table 'CippLogs' -Method 'GET' -Requests 3 -Received 300 }
        Start-TableStatisticsFlush
        Start-TableStatisticsFlush

        $File = [CIPP.CippJson]::ConvertFromJson([System.IO.File]::ReadAllText($script:FilePath))
        $File.date | Should -Be $script:At.ToString('yyyy-MM-dd')
        @($File.rows).Count | Should -Be 1
        $File.rows[0].minute | Should -Be ($script:At.Minute - $script:At.Minute % 15)
        $File.rows[0].requests | Should -Be 6
        $File.rows[0].bytesReceived | Should -Be 600
        ($script:Saved | Select-Object -Last 1).Requests | Should -Be 6
        Test-Path "$script:FilePath.tmp" | Should -BeFalse
    }

    It 'keeps errors per status code, adding a second run to the file''s counts' {
        Mock Get-AzDataTableStatistic {
            New-Stat -Table 'Locks' -Method 'BATCH' -Requests 2 -Errors 2 -ErrorCodes @{ '409' = 1; '5xx' = 1 }
            New-Stat -Table 'Config' -Method 'GET' -Requests 1
        }
        Start-TableStatisticsFlush
        Start-TableStatisticsFlush

        $File = [CIPP.CippJson]::ConvertFromJson([System.IO.File]::ReadAllText($script:FilePath))
        $Locks = @($File.rows).Where({ $_.table -eq 'Locks' })[0]
        $Locks.errorCodes.'409' | Should -Be 2
        $Locks.errorCodes.'5xx' | Should -Be 2
        $null -eq @($File.rows).Where({ $_.table -eq 'Config' })[0].errorCodes | Should -BeTrue
        $Saved = $script:Saved | Where-Object { $_.Table -eq 'Locks' } | Select-Object -Last 1
        @([CIPP.CippJson]::ConvertFromJson($Saved.Methods))[0].errorCodes.'409' | Should -Be 2
    }

    It 'keeps an earlier quarter hour in the file without saving it again' {
        $Earlier = ($script:At.Minute - $script:At.Minute % 15 + 45) % 60
        $Seed = [ordered]@{ rows = @([ordered]@{ hour = $script:At.Hour; minute = $Earlier; table = 'Old'; method = 'GET'; requests = 9; bytesSent = 0; bytesReceived = 0; errors = 0; throttled = 0 }) }
        [System.IO.File]::WriteAllText($script:FilePath, [CIPP.CippJson]::ToJson($Seed, 5))
        Mock Get-AzDataTableStatistic { New-Stat -Table 'Config' -Method 'GET' -Requests 1 }
        Start-TableStatisticsFlush

        @([CIPP.CippJson]::ConvertFromJson([System.IO.File]::ReadAllText($script:FilePath)).rows).Count | Should -Be 2
        @($script:Saved.Table) | Should -Be @('Config')
    }

    It 'removes day files older than 14 days and keeps newer ones' {
        $Old = Join-Path $script:LogDir ('table-stats-{0}.json' -f [DateTime]::UtcNow.AddDays(-15).ToString('yyyyMMdd'))
        $Recent = Join-Path $script:LogDir ('table-stats-{0}.json' -f [DateTime]::UtcNow.AddDays(-13).ToString('yyyyMMdd'))
        Set-Content -Path $Old -Value '{"rows":[]}'
        Set-Content -Path $Recent -Value '{"rows":[]}'
        Mock Get-AzDataTableStatistic { New-Stat -Table 'Config' -Method 'GET' -Requests 1 }
        Start-TableStatisticsFlush

        Test-Path $Old | Should -BeFalse
        Test-Path $Recent | Should -BeTrue
    }

    It 'logs an error instead of throwing when saving fails' {
        Mock Get-AzDataTableStatistic { New-Stat -Table 'Config' -Method 'GET' -Requests 1 }
        Mock Add-CIPPAzDataTableEntity { throw 'table down' }
        { Start-TableStatisticsFlush } | Should -Not -Throw
        Should -Invoke Write-LogMessage -ParameterFilter { $sev -eq 'Error' } -Times 1
    }
}
