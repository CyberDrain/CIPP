[CmdletBinding()]
param (
    [Parameter()]
    [string]
    $Packagename,

    [Parameter()]
    [switch]
    $InstallChoco,

    [Parameter()]
    [string]
    $CustomRepo,

    [Parameter()]
    [string]
    $CustomArguments,

    [Parameter()]
    [switch]
    $Trace
)

try {
    if ($Trace) { Start-Transcript -Path (Join-Path $env:windir "\temp\choco-$Packagename-trace.log") }
    $chocoPath = "$($env:SystemDrive)\ProgramData\chocolatey\bin\choco.exe"

    if ($InstallChoco) {
        if (-not (Test-Path $chocoPath)) {
            try {
                Set-ExecutionPolicy Bypass -Scope Process -Force; [System.Net.ServicePointManager]::SecurityProtocol = [System.Net.ServicePointManager]::SecurityProtocol -bor 3072; Invoke-Expression ((New-Object System.Net.WebClient).DownloadString('https://chocolatey.org/install.ps1'))
                $chocoPath = "$($env:SystemDrive)\ProgramData\chocolatey\bin\choco.exe"
            }
            catch {
                Write-Host "InstallChoco Error: $($_.Exception.Message)"
            }
        }
    }

    try {
        $SourceArgs = @(if ($CustomRepo) { '--source', $CustomRepo })
        $CustomArgsArray = @(if ($CustomArguments) { $CustomArguments -split '\s+' })
        # upgrade also installs a package that is missing, on every Chocolatey version
        Write-Host "Installing or upgrading $Packagename"
        & "$chocoPath" upgrade $Packagename -y $SourceArgs $CustomArgsArray
        $ExitCode = $LASTEXITCODE
        Write-Host 'Completed.'
    }
    catch {
        Write-Host "Install/upgrade error: $($_.Exception.Message)"
        $ExitCode = 1
    }

}
catch {
    Write-Host "Error encountered: $($_.Exception.Message)"
    $ExitCode = 1
}
finally {
    if ($Trace) { Stop-Transcript }
}

# Intune runs this without -File, where exit alone turns every non-zero code into 1.
$host.SetShouldExit($ExitCode)
exit $ExitCode
