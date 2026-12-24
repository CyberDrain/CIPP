# A request that times out is cancelled and tried again with twice the time, and a call that never answers is reported as timed out.
BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    Add-Type -Path (Join-Path $RepoRoot 'Shared/CIPPSharp/bin/CIPPSharp.dll')
    # /slow answers after 1.5 s; /flaky holds its first connection open and answers the rest at once; anything else never answers.
    $script:Listener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, 0)
    $script:Listener.Start()
    $script:Base = "http://127.0.0.1:$($script:Listener.LocalEndpoint.Port)"
    $script:Server = [powershell]::Create().AddScript({
            param($Listener)
            $Held = [System.Collections.Generic.List[object]]::new()
            $Flaky = 0
            while ($true) {
                try { $Client = $Listener.AcceptTcpClient() } catch { break }
                $Stream = $Client.GetStream()
                $Reader = [System.IO.StreamReader]::new($Stream, [System.Text.Encoding]::ASCII, $false, 1024, $true)
                $Path = ($Reader.ReadLine() -split ' ')[1]
                while ($Reader.ReadLine()) { }
                $Answer = [System.Text.Encoding]::ASCII.GetBytes("HTTP/1.1 200 OK`r`nContent-Type: application/json`r`nContent-Length: 2`r`nConnection: close`r`n`r`n[]")
                if ($Path -eq '/slow') {
                    Start-Sleep -Milliseconds 1500
                    try { $Stream.Write($Answer, 0, $Answer.Length); $Stream.Flush() } catch { }
                    $Client.Close()
                } elseif ($Path -eq '/flaky' -and ++$Flaky -gt 1) {
                    $Stream.Write($Answer, 0, $Answer.Length); $Stream.Flush(); $Client.Close()
                } else {
                    $Held.Add($Client)
                }
            }
        }).AddArgument($script:Listener)
    $null = $script:Server.BeginInvoke()

    function Invoke-One([string]$Path, [int]$TimeoutSec, [int]$Retries) {
        $Request = [CIPP.CIPPConcurrentRequest]::new(); $Request.Uri = "$script:Base$Path"; $Request.TimeoutSec = $TimeoutSec
        $Queue = [CIPP.CIPPConcurrentQueue]::new(1, $Retries)
        try { $null = $Queue.Add($Request); $Queue.Next() } finally { $Queue.Dispose() }
    }
}

AfterAll { $script:Listener.Stop(); $script:Server.Dispose() }

Describe 'CIPPConcurrentQueue request timeouts' {
    It 'tries a slow response again with twice the time, so one that is merely slow still arrives' {
        $Result = Invoke-One '/slow' 1 2
        $Result.IsSuccess | Should -BeTrue
        $Result.Attempts | Should -Be 2
    }

    It 'treats a stalled first try as a fresh start' {
        $Result = Invoke-One '/flaky' 1 2
        $Result.IsSuccess | Should -BeTrue
        $Result.Attempts | Should -Be 2
    }

    It 'reports a call that never answers as timed out once its tries are used' {
        $Result = Invoke-One '/hang' 1 1
        $Result.IsSuccess | Should -BeFalse
        $Result.TimedOut | Should -BeTrue
        $Result.Attempts | Should -Be 2
    }

    It 'doubles the time on each retry up to 100 seconds, and leaves a limit of 100 seconds alone' {
        $Method = [CIPP.CIPPRestClient].GetMethod('RetryTimeout', [System.Reflection.BindingFlags]'NonPublic,Static')
        $Time = { param($Seconds, $Attempt) $Method.Invoke($null, @($Seconds, $Attempt)) }
        (& $Time 20 1) | Should -Be 20
        (& $Time 20 2) | Should -Be 40
        (& $Time 20 3) | Should -Be 80
        (& $Time 20 4) | Should -Be 100
        (& $Time 100 1) | Should -Be 100
        (& $Time 100 3) | Should -Be 100
        (& $Time 300 2) | Should -Be 300
    }
}
