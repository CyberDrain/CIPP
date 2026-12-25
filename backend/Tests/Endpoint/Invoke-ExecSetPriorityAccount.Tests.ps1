# Pester tests for Invoke-ExecSetPriorityAccount

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    class HttpResponseContext {
        [int]$StatusCode
        [object]$Body
    }

    function New-ExoRequest { param($tenantid, $cmdlet, $cmdParams) }
    function Write-LogMessage { param($headers, $API, $tenant, $message, $sev, $LogData) }
    function Get-CippException { param($Exception) [pscustomobject]@{ NormalizedError = $Exception.Exception.Message } }
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Get-CippErrorStatusCode.ps1')

    $EndpointPath = Join-Path $RepoRoot 'Modules/CIPPHTTP/Public/Entrypoints/HTTP Functions/Email-Exchange/Administration/Invoke-ExecSetPriorityAccount.ps1'
    . ([ScriptBlock]::Create("using namespace System.Net`n" + (Get-Content -LiteralPath $EndpointPath -Raw)))

    function Invoke-Endpoint {
        param($Body)
        Invoke-ExecSetPriorityAccount -Request ([pscustomobject]@{ Params = @{ CIPPEndpoint = 'ExecSetPriorityAccount' }; Headers = @{}; Body = [pscustomobject]$Body })
    }
}

Describe 'Invoke-ExecSetPriorityAccount' {
    BeforeEach {
        Mock New-ExoRequest {}
        Mock Write-LogMessage {}
    }

    It 'sends VIP <Expected> when the request holds <Sent>' -ForEach @(
        @{ Sent = 'true'; Expected = $true }
        @{ Sent = $true; Expected = $true }
        @{ Sent = 'false'; Expected = $false }
        @{ Sent = $false; Expected = $false }
    ) {
        $Response = Invoke-Endpoint @{ tenantFilter = 'contoso.onmicrosoft.com'; ID = 'ceo@contoso.com'; PriorityAccount = $Sent }

        $Response.StatusCode | Should -Be 200
        Should -Invoke New-ExoRequest -Times 1 -Exactly -ParameterFilter {
            $tenantid -eq 'contoso.onmicrosoft.com' -and $cmdlet -eq 'Set-User' -and $cmdParams.Identity -eq 'ceo@contoso.com' -and $cmdParams.VIP -eq $Expected
        }
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Info' }
    }

    It 'refuses a request without <Missing> and writes nothing' -ForEach @(
        @{ Missing = 'an account'; Body = @{ tenantFilter = 'contoso.onmicrosoft.com'; PriorityAccount = $true } }
        @{ Missing = 'a choice'; Body = @{ tenantFilter = 'contoso.onmicrosoft.com'; ID = 'ceo@contoso.com' } }
    ) {
        (Invoke-Endpoint $Body).StatusCode | Should -Be 400
        Should -Invoke New-ExoRequest -Times 0 -Exactly
    }

    It 'answers 500 and logs an error when Exchange refuses' {
        Mock New-ExoRequest { throw 'Exchange said no' }

        $Response = Invoke-Endpoint @{ tenantFilter = 'contoso.onmicrosoft.com'; ID = 'ceo@contoso.com'; PriorityAccount = $true }

        $Response.StatusCode | Should -Be 500
        $Response.Body.Results | Should -BeLike '*Exchange said no*'
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Error' }
    }
}
