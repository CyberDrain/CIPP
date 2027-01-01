# The Query action turns a pipe-separated log query into LogBridge arguments. A '|' inside quotes belongs to the
# regex, not the query, and a filter that gets lost returns unrelated lines. LogBridge lives in Craft; the stand-in
# records the regex it is asked for.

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
        public static int Tail;
        public static string GetLogDirectory() { return Directory; }
        public static string[] ReadLog(int tail, string level, string search, string file, System.DateTime? from, System.DateTime? to, string exclude, string regex, bool newest) {
            Tail = tail; Level = level; Search = search; Regex = regex; return new string[0];
        }
        public static string[] SearchAllFiles(string search, string level, System.DateTime? from, System.DateTime? to, int tail, string exclude, string regex, bool newest) {
            Tail = tail; Level = level; Search = search; Regex = regex; return new string[0];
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
    It 'keeps a | inside a quoted regex and still applies the clauses around it' {
        (Invoke-LogQuery 'where Level in ("ERR", "CRT") | where Message matches regex "timeout|timed out" | take 7').StatusCode | Should -Be 200

        [Craft.Services.LogBridge]::Regex | Should -BeExactly 'timeout|timed out'
        [Craft.Services.LogBridge]::Level | Should -BeExactly 'ERR,CRT'
        [Craft.Services.LogBridge]::Tail | Should -Be 7
    }

    It 'a stray quote in a search text does not cost the other clauses' {
        $null = Invoke-LogQuery "where Level == `"ERR`"`n| where Message contains `"12`" disk`"`n| take 7"

        [Craft.Services.LogBridge]::Level | Should -BeExactly 'ERR'
        [Craft.Services.LogBridge]::Search | Should -BeExactly '12" disk'
        [Craft.Services.LogBridge]::Tail | Should -Be 7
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
