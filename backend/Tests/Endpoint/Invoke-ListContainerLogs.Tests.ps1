# The Query action turns a pipe-separated log query into LogBridge arguments. A '|' inside quotes belongs to the
# regex, not the query, and a filter that gets lost returns unrelated lines. LogBridge lives in Craft; the stand-in
# records the regex it is asked for and, like Craft, cuts to the last lines of the log.

BeforeDiscovery {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath)))
    $PresetPath = Join-Path $RepoRoot 'frontend/src/data/ContainerLogPresets.json'
    $RegexPresets = @(Get-Content $PresetPath -Raw | ConvertFrom-Json) | Where-Object { $_.query -match 'matches regex' } |
        ForEach-Object { @{ Name = $_.name; Query = $_.query } }
}

BeforeAll {
    # Same stand-in as Start-TableStatisticsFlush.Tests.ps1: the first file to load defines the type for the run.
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
    $TypeAccelerators = [PowerShell].Assembly.GetType('System.Management.Automation.TypeAccelerators')
    if (-not ([System.Management.Automation.PSTypeName]'HttpStatusCode').Type) {
        $TypeAccelerators::Add('HttpStatusCode', [System.Net.HttpStatusCode])
    }
    class HttpResponseContext { [int]$StatusCode; [object]$Body }

    $BackendRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    . (Get-ChildItem -Path (Join-Path $BackendRoot 'Modules') -Recurse -Filter 'Invoke-ListContainerLogs.ps1' -File | Select-Object -First 1 -ExpandProperty FullName)

    function Invoke-LogQuery($Query) {
        Invoke-ListContainerLogs -Request ([pscustomobject]@{
                Params = @{ CIPPEndpoint = 'ListContainerLogs' }
                Query  = [pscustomobject]@{ Action = 'Query'; Query = $Query }
            })
    }
}

Describe 'Invoke-ListContainerLogs Query' {
    BeforeAll { [Craft.Services.LogBridge]::Lines = 1..9 | ForEach-Object { "2026-01-01T00:00:0$_.000Z [INF] entry $_" } }
    AfterAll { [Craft.Services.LogBridge]::Lines = @() }

    It 'keeps a | inside a quoted regex and still applies the clauses around it' {
        $Response = Invoke-LogQuery 'where Level in ("ERR", "CRT") | where Message matches regex "timeout|timed out" | take 7'

        $Response.StatusCode | Should -Be 200

        [Craft.Services.LogBridge]::Regex | Should -BeExactly 'timeout|timed out'
        [Craft.Services.LogBridge]::Level | Should -BeExactly 'ERR,CRT'
        $Response.Body.Results.Count | Should -Be 7
    }

    It 'a stray quote in a search text does not cost the other clauses' {
        $Response = Invoke-LogQuery "where Level == `"ERR`"`n| where Message contains `"12`" disk`"`n| take 7"

        [Craft.Services.LogBridge]::Level | Should -BeExactly 'ERR'
        [Craft.Services.LogBridge]::Search | Should -BeExactly '12" disk'
        $Response.Body.Results.Count | Should -Be 7
    }

    It 'the preset <Name> filters on its regex' -ForEach $RegexPresets {
        $Sample = @{
            'Graph API Errors'                 = '[ERR] [API] Graph request failed'
            'Token / Auth Issues'              = '[WRN] [API] 401 returned'
            'Timeout Errors'                   = '[ERR] [API] the request timed out'
            'Out of Memory / Watchdog Restarts' = '[ERR] System.OutOfMemoryException'
            'Slow Requests (HTTP timings)'     = '[INF] [HTTP] 775d54b3 Invoke-ListUsers 200 12345ms'
        }[$Name]
        $Sample | Should -Not -BeNullOrEmpty -Because 'every regex preset needs a sample line here'

        $null = Invoke-LogQuery $Query

        [Craft.Services.LogBridge]::Regex | Should -Not -BeNullOrEmpty
        $Sample | Should -Match ([Craft.Services.LogBridge]::Regex)
        '[INF] [HTTP] 775d54b3 Invoke-ListUsers 200 76ms' | Should -Not -Match ([Craft.Services.LogBridge]::Regex)
    }
}

Describe 'Invoke-ListContainerLogs line limit' {
    BeforeAll {
        [Craft.Services.LogBridge]::Lines = @(
            '2026-01-01T00:00:01.000Z [INF] one'
            '2026-01-01T00:00:02.000Z [INF] two'
            '2026-01-01T00:00:03.000Z [ERR] three'
            1..5 | ForEach-Object { "   at Made.Up.Frame$_()" }
            ''
        )
    }
    AfterAll { [Craft.Services.LogBridge]::Lines = @() }

    It '<Name> returns the newest two entries when the log ends in a stack trace' -ForEach @(
        @{ Name = 'ReadLog newest first'; Expected = 'three', 'two'; Query = @{ Action = 'ReadLog'; Tail = '2'; SortDesc = 'true' } }
        @{ Name = 'ReadLog oldest first'; Expected = 'two', 'three'; Query = @{ Action = 'ReadLog'; Tail = '2' } }
        @{ Name = 'SearchAll'; Expected = 'three', 'two'; Query = @{ Action = 'SearchAll'; Tail = '2'; SortDesc = 'true' } }
        @{ Name = 'Query'; Expected = 'three', 'two'; Query = @{ Action = 'Query'; Query = 'take 2 | sort by Timestamp desc' } }
        @{ Name = 'Query search all files'; Expected = 'two', 'three'; Query = @{ Action = 'Query'; Query = 'search all files | take 2 | sort by Timestamp asc' } }
    ) {
        $Response = Invoke-ListContainerLogs -Request ([pscustomobject]@{
                Params = @{ CIPPEndpoint = 'ListContainerLogs' }
                Query  = [pscustomobject]$Query
            })

        $Response.Body.Results.Message | Should -Be $Expected
    }
}
