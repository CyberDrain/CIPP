# Pester tests for the bundled Chocolatey package: the encrypted scripts are the ones in the repo, Choco.App.xml
# describes the package, and the scripts hand choco's exit code to Intune.

BeforeAll {
    $script:ChocoRoot = Join-Path (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)) 'AddChocoApp'
    $App = ([xml](Get-Content -Raw (Join-Path $script:ChocoRoot 'Choco.App.xml'))).ApplicationInfo
    $script:Info = $App.EncryptionInfo
    $script:UnencryptedSize = [int]$App.UnencryptedContentSize
    # [HMAC 32][IV 16][ciphertext]
    $script:Payload = [IO.File]::ReadAllBytes((Join-Path $script:ChocoRoot $App.FileName))
    $Aes = [Security.Cryptography.Aes]::Create()
    $Aes.Key = [Convert]::FromBase64String($script:Info.EncryptionKey)
    $script:Plain = $Aes.DecryptCbc([byte[]]$script:Payload[48..($script:Payload.Length - 1)], [Convert]::FromBase64String($script:Info.InitializationVector))
    $script:Package = Join-Path $TestDrive 'package'
    [IO.Compression.ZipFile]::ExtractToDirectory([IO.MemoryStream]::new($script:Plain), $script:Package)
}

Describe 'Chocolatey Intune package' {
    It 'has the size, digest, IV and MAC that Choco.App.xml states' {
        $script:Plain.Length | Should -Be $script:UnencryptedSize
        [Convert]::ToBase64String([Security.Cryptography.SHA256]::HashData($script:Plain)) | Should -BeExactly $script:Info.FileDigest
        [Convert]::ToBase64String($script:Payload, 32, 16) | Should -BeExactly $script:Info.InitializationVector
        [Convert]::ToBase64String($script:Payload, 0, 32) | Should -BeExactly $script:Info.Mac
        [Convert]::ToBase64String([Security.Cryptography.HMACSHA256]::HashData([Convert]::FromBase64String($script:Info.MacKey), [byte[]]$script:Payload[32..($script:Payload.Length - 1)])) | Should -BeExactly $script:Info.Mac
    }

    It 'contains the scripts in the repo and nothing else' {
        (Get-ChildItem $script:Package -Recurse -File).Name | Sort-Object | Should -Be @('Install.ps1', 'Uninstall.ps1')
        foreach ($Name in 'Install.ps1', 'Uninstall.ps1') {
            (Get-FileHash (Join-Path $script:Package $Name)).Hash | Should -Be (Get-FileHash (Join-Path $script:ChocoRoot "IntunePackage/$Name")).Hash -Because "$Name in the package must be rebuilt when it changes in the repo"
        }
    }
}

# Runs the packaged scripts the way Intune does: without -File, on Windows in Windows PowerShell.
Describe 'Chocolatey package exit codes' {
    BeforeDiscovery {
        $Cases = @(
            @{ Script = 'Install.ps1'; Action = 'upgrade'; Code = 0; Expected = 0 }
            @{ Script = 'Install.ps1'; Action = 'upgrade'; Code = 42; Expected = 42 }
            @{ Script = 'Install.ps1'; Action = 'upgrade'; Code = 3010; Expected = 3010 }
            @{ Script = 'Install.ps1'; Action = 'upgrade'; Code = 1641; Expected = 1641 }
            @{ Script = 'Install.ps1'; Action = 'upgrade'; Code = 1618; Expected = 1618 }
            # the custom source must reach choco as --source and its value, two arguments
            @{ Script = 'Install.ps1'; Action = 'upgrade'; Code = 0; Expected = 0; Source = 'https://feed.example/my feed' }
            @{ Script = 'Uninstall.ps1'; Action = 'uninstall'; Code = 0; Expected = 0 }
            @{ Script = 'Uninstall.ps1'; Action = 'uninstall'; Code = 42; Expected = 42 }
            @{ Script = 'Uninstall.ps1'; Action = 'uninstall'; Code = 3010; Expected = 3010 }
            @{ Script = 'Uninstall.ps1'; Action = 'uninstall'; Code = 1605; Expected = 0 }
            @{ Script = 'Uninstall.ps1'; Action = 'uninstall'; Code = 1614; Expected = 0 }
        ).Where({ $IsWindows -or $_.Code -lt 256 }) # Linux exit codes are one byte
    }

    BeforeAll {
        # A stand-in for choco.exe: lists FAKE_LIST, returns FAKE_CODE for the verb FAKE_VERB and 99 for any other,
        # and 98 when FAKE_SOURCE is set but is not the argument right after --source.
        $script:Drive = Join-Path $TestDrive 'drive'
        $Choco = Join-Path (New-Item -ItemType Directory -Path (Join-Path $script:Drive 'ProgramData/chocolatey/bin')) 'choco.exe'
        if ($IsWindows) {
            Set-Content (Join-Path $TestDrive 'choco.cs') 'using System; class P { static string E(string n) { return Environment.GetEnvironmentVariable(n); } static int Main(string[] a) { if (a[0] == "list") { Console.WriteLine(E("FAKE_LIST")); return 0; } string s = E("FAKE_SOURCE"); if (!string.IsNullOrEmpty(s) && Array.IndexOf(a, s) != Array.IndexOf(a, "--source") + 1) { return 98; } return a[0] == E("FAKE_VERB") ? int.Parse(E("FAKE_CODE")) : 99; } }'
            $null = & (Join-Path $env:windir 'Microsoft.NET\Framework64\v4.0.30319\csc.exe') /nologo "/out:$Choco" (Join-Path $TestDrive 'choco.cs')
            $script:PowerShell = Join-Path $env:windir 'System32\WindowsPowerShell\v1.0\powershell.exe'
            $script:Arguments = '-ExecutionPolicy Bypass'
        } else {
            [IO.File]::WriteAllText($Choco, "#!/bin/sh`n[ `"`$1`" = list ] && { echo `"`$FAKE_LIST`"; exit 0; }`nif [ -n `"`$FAKE_SOURCE`" ]; then ok=; prev=; for a in `"`$@`"; do [ `"`$prev`" = --source ] && [ `"`$a`" = `"`$FAKE_SOURCE`" ] && ok=1; prev=`$a; done; [ -z `"`$ok`" ] && exit 98; fi`n[ `"`$1`" = `"`$FAKE_VERB`" ] && exit `"`$FAKE_CODE`"`nexit 99`n")
            chmod +x $Choco
            $script:PowerShell = 'pwsh'
            $script:Arguments = '-NoProfile -Command' # what powershell.exe assumes when neither is given
        }
        $Choco | Should -Exist

        function Invoke-PackagedScript($Script, $Action, $Code, $Installed, $Drive = $script:Drive, $Source) {
            $Start = [Diagnostics.ProcessStartInfo]::new($script:PowerShell, "$script:Arguments .\$Script -Packagename 'probe'$(if ($Source) { " -CustomRepo '$Source'" })")
            $Start.WorkingDirectory = $script:Package
            $Start.RedirectStandardOutput = $Start.RedirectStandardError = $true
            $null = $Start.Environment.Remove('PSModulePath')
            $Start.Environment['SystemDrive'] = $Drive
            $Start.Environment['FAKE_VERB'] = $Action
            $Start.Environment['FAKE_CODE'] = "$Code"
            $Start.Environment['FAKE_LIST'] = "$Installed"
            $Start.Environment['FAKE_SOURCE'] = "$Source"
            $Process = [Diagnostics.Process]::Start($Start)
            $null = $Process.StandardError.ReadToEndAsync()
            $null = $Process.StandardOutput.ReadToEnd()
            $Process.WaitForExit()
            $Process.ExitCode
        }
    }

    It '<Script> exits <Expected> when choco <Action> returns <Code>' -ForEach $Cases {
        Invoke-PackagedScript $Script $Action $Code $Installed -Source $Source | Should -Be $Expected
    }

    It '<_> exits 1 when choco.exe is missing' -ForEach 'Install.ps1', 'Uninstall.ps1' {
        Invoke-PackagedScript $_ '' 0 '' $TestDrive | Should -Be 1
    }
}
