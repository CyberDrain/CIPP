[CmdletBinding()]
param (
    [Parameter()]
    [string]
    $Packagename
)
$chocoPath = "$($env:SystemDrive)\ProgramData\chocolatey\bin\choco.exe"
try {
    & $Chocopath uninstall $Packagename -y
    # 1605 and 1614 mean the software is already gone; the app has no return codes for them.
    $ExitCode = if ($LASTEXITCODE -in 1605, 1614) { 0 } else { $LASTEXITCODE }
}
catch {
    Write-Host "Uninstall error: $($_.Exception.Message)"
    $ExitCode = 1
}

# Intune runs this without -File, where exit alone turns every non-zero code into 1.
$host.SetShouldExit($ExitCode)
exit $ExitCode
