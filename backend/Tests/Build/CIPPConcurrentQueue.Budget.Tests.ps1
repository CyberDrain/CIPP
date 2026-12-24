# The queue's byte budget (against a local listener standing in for the Management API) and RawSearch, the byte-level text search.
BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    Add-Type -Path (Join-Path $RepoRoot 'Shared/CIPPSharp/bin/CIPPSharp.dll')
    $script:Port = Get-Random -Minimum 20000 -Maximum 40000
    $script:Base = "http://localhost:$script:Port"
    $script:Bodies = [hashtable]::Synchronized(@{})
    $script:Listener = [System.Net.HttpListener]::new()
    $script:Listener.Prefixes.Add("http://localhost:$script:Port/")
    $script:Listener.Start()
    $script:Server = [powershell]::Create().AddScript({
            param($Listener, $Bodies)
            while ($Listener.IsListening) {
                try { $Context = $Listener.GetContext() } catch { break }
                $Body = $Bodies[$Context.Request.Url.AbsolutePath]
                if ($null -eq $Body) { $Context.Response.StatusCode = 404; $Context.Response.Close(); continue }
                try { $Context.Response.OutputStream.Write($Body, 0, $Body.Length); $Context.Response.Close() } catch { }
            }
        }).AddArgument($script:Listener).AddArgument($script:Bodies)
    $null = $script:Server.BeginInvoke()

    function Set-Body([string]$Path, [int]$PadBytes) { $script:Bodies[$Path] = [System.Text.Encoding]::UTF8.GetBytes('[{"Id":"x"}]' + (' ' * $PadBytes)) }
    function New-Request([string]$Path) { $R = [CIPP.CIPPConcurrentRequest]::new(); $R.Uri = "$script:Base$Path"; $R.TimeoutSec = 20; $R }
    function Find-Text([string]$Body, [string[]]$Needles, [switch]$Utf16) {
        $Bytes = if ($Utf16) { [System.Text.Encoding]::Unicode.GetPreamble() + [System.Text.Encoding]::Unicode.GetBytes($Body) } else { [System.Text.Encoding]::UTF8.GetBytes($Body) }
        , [CIPP.RawSearch]::Find($Bytes, $Needles)
    }
}

AfterAll { $script:Listener.Stop(); $script:Server.Dispose() }

Describe 'RawSearch' {
    It 'finds text ignoring case, and says which needles it found' {
        (Find-Text '[{"Operation":"MailItemsAccessed","Id":"1"}]' @('"Name":"Operation"', 'mailitemsaccessed', 'FileDeleted')) | Should -Be @($false, $true, $false)
    }

    It 'finds a needle at the very start and the very end of a body, and rejects one that is cut short' {
        (Find-Text 'AlphaStart ... [{"Id":"1"}] ... omegaEnd' @('alphastart', 'OMEGAEND', 'middle', 'omegaend!')) | Should -Be @($true, $true, $false, $false)
    }

    It 'finds a needle with non-ASCII text the way the string comparison does' {
        $Body = '[{"Operation":"Update application ' + [char]0x2013 + ' Certificates and secrets management "}]'
        (Find-Text $Body @(('update application ' + [char]0x2013 + ' certificates'))) | Should -Be @($true)
    }

    It 'searches a UTF-16 body too' {
        (Find-Text '[{"Operation":"FileDeleted"}]' @('filedeleted', 'nothere') -Utf16) | Should -Be @($true, $false)
    }

    It 'searches a body that was read as text, with no bytes, instead of reporting it empty' {
        $Response = [CIPP.HttpResult]@{ StatusCode = 200; IsSuccess = $true; Content = '[{"Operation":"FileDeleted"}]' }
        $Response.ContentBytes | Should -BeNullOrEmpty
        $Hits = [CIPP.RawSearch]::Find($Response, [string[]]@('filedeleted', 'nothere', ''))
        $Hits | Should -Be @($true, $false, $true)
    }

    It 'matches an empty needle, as a string search does' {
        (Find-Text '[]' @('')) | Should -Be @($true)
    }

    It 'finds a needle among many look-alikes' {
        $Body = ('"Name":"Operatio",' * 5000) + '"Name":"Operation"'
        (Find-Text $Body @('"Name":"Operation"', '"Name":"Operatiox"')) | Should -Be @($true, $false)
    }
}

Describe 'CIPPConcurrentQueue byte budget' {
    It 'is cancelled by Dispose: waiting requests stop, results nobody took are dropped, and a second Dispose is harmless' {
        foreach ($i in 1..6) { Set-Body "/disp$i" (1MB) }
        $Queue = [CIPP.CIPPConcurrentQueue]::new(2, 0, $null, 1MB)
        foreach ($i in 1..6) { $null = $Queue.Add((New-Request "/disp$i")) }
        $null = $Queue.Next()
        $Queue.Dispose()
        { $Queue.Next() } | Should -Throw
        { $Queue.Dispose() } | Should -Not -Throw
    }

    It 'holds fewer bodies at once when they are big, and still delivers every one' {
        foreach ($i in 1..16) { Set-Body "/big$i" (1MB) }
        $Queue = [CIPP.CIPPConcurrentQueue]::new(16, 0, $null, 3MB)
        foreach ($i in 1..16) { $null = $Queue.Add((New-Request "/big$i")) }
        $Got = 0
        while ($null -ne ($Done = $Queue.Next())) { $Got++; $Done.IsSuccess | Should -BeTrue; Start-Sleep -Milliseconds 40 }
        $Got | Should -Be 16
        # The budget is 3 MB and each body about 1 MB: the bodies held never pass the budget by more than one body, and few run at once.
        $Queue.PeakBufferedBytes | Should -BeLessOrEqual (4MB + 64KB)
        $Queue.PeakInFlight | Should -BeLessOrEqual 5
    }

    It 'still delivers a body bigger than the whole budget' {
        foreach ($i in 1..4) { Set-Body "/huge$i" (2MB) }
        $Queue = [CIPP.CIPPConcurrentQueue]::new(8, 0, $null, 1MB)
        foreach ($i in 1..4) { $null = $Queue.Add((New-Request "/huge$i")) }
        $Got = 0
        while ($null -ne ($Done = $Queue.Next())) { $Got++; $Done.IsSuccess | Should -BeTrue }
        $Got | Should -Be 4
    }

    It 'does not limit anything when no budget is given' {
        foreach ($i in 1..8) { Set-Body "/free$i" (512KB) }
        $Queue = [CIPP.CIPPConcurrentQueue]::new(8, 0)
        foreach ($i in 1..8) { $null = $Queue.Add((New-Request "/free$i")) }
        Start-Sleep -Milliseconds 800
        $Queue.PeakBufferedBytes | Should -BeGreaterThan 3MB
        while ($null -ne $Queue.Next()) { }
    }
}
