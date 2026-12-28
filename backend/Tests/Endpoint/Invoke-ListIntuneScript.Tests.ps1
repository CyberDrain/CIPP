BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $FunctionPath = Get-ChildItem -Path (Join-Path $RepoRoot 'Modules') -Recurse -Filter 'Invoke-ListIntuneScript.ps1' -File -ErrorAction SilentlyContinue |
        Select-Object -First 1 -ExpandProperty FullName
    if (-not $FunctionPath) { throw 'Could not locate Invoke-ListIntuneScript.ps1 under Modules/' }

    class HttpResponseContext {
        [int]$StatusCode
        [object]$Body
    }

    $TypeAccelerators = [PowerShell].Assembly.GetType('System.Management.Automation.TypeAccelerators')
    if (-not ([System.Management.Automation.PSTypeName]'HttpStatusCode').Type) {
        $TypeAccelerators::Add('HttpStatusCode', [System.Net.HttpStatusCode])
    }

    function New-GraphBulkRequest { param($Requests, $tenantid) }
    function Write-LogMessage { param($headers, $API, $tenant, $message, $Sev, $LogData) }
    function Get-CippException { param($Exception) @{ NormalizedError = "$Exception" } }

    . $FunctionPath
}

Describe 'Invoke-ListIntuneScript' {
    It 'returns the Graph error when the tenant cannot be reached' {
        Mock Write-LogMessage {}
        Mock New-GraphBulkRequest { throw 'AADSTS65001: consent is missing' }

        $Response = Invoke-ListIntuneScript -Request ([pscustomobject]@{ Query = @{ tenantFilter = 'contoso.com' } })

        $Response.StatusCode | Should -Be 500
        $Response.Body.Results | Should -Match 'AADSTS65001: consent is missing'
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $Sev -eq 'Error' -and $tenant -eq 'contoso.com' }
    }
}
