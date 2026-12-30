BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    class HttpResponseContext {
        [int]$StatusCode
        [object]$Body
        [object]$ContentType
    }
    function Write-LogMessage { param($headers, $API, $tenant, $message, $Sev, $LogData) }
    function Get-CippException { param($Exception) [pscustomobject]@{ NormalizedError = "$Exception" } }
    function New-ExoRequest { param($tenantid, $cmdlet, $cmdParams, $useSystemMailbox) }

    $EndpointPath = Join-Path $RepoRoot 'Modules/CIPPHTTP/Public/Entrypoints/HTTP Functions/Email-Exchange/Transport/Invoke-EditTransportRule.ps1'
    . ([ScriptBlock]::Create("using namespace System.Net`n" + (Get-Content -LiteralPath $EndpointPath -Raw)))
}

Describe 'Invoke-EditTransportRule state' {
    BeforeEach {
        Mock New-ExoRequest { }
    }

    It 'runs <Cmdlet> for state <State>' -ForEach @(
        @{ State = 'enable'; Cmdlet = 'Enable-TransportRule' }
        @{ State = 'Enabled'; Cmdlet = 'Enable-TransportRule' }
        @{ State = 'Disable'; Cmdlet = 'Disable-TransportRule' }
        @{ State = 'disabled'; Cmdlet = 'Disable-TransportRule' }
    ) {
        $Request = [pscustomobject]@{ Params = @{ CIPPEndpoint = 'EditTransportRule' }; Headers = @{}; Query = @{ tenantFilter = 'contoso.com'; guid = 'abc'; state = $State } }
        $Response = Invoke-EditTransportRule -Request $Request -TriggerMetadata $null
        $Response.StatusCode | Should -Be 200
        Should -Invoke New-ExoRequest -Times 1 -Exactly -ParameterFilter { $cmdlet -eq $Cmdlet }
    }

    It 'refuses state <State> without touching the rule' -ForEach @(
        @{ State = 'enabel' }
        @{ State = $null }
    ) {
        $Request = [pscustomobject]@{ Params = @{ CIPPEndpoint = 'EditTransportRule' }; Headers = @{}; Query = @{ tenantFilter = 'contoso.com'; guid = 'abc'; state = $State } }
        $Response = Invoke-EditTransportRule -Request $Request -TriggerMetadata $null
        $Response.StatusCode | Should -Be 400
        Should -Invoke New-ExoRequest -Times 0 -Exactly
    }
}
