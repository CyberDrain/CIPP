BeforeAll {
    $BackendRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $Accelerators = [psobject].Assembly.GetType('System.Management.Automation.TypeAccelerators')
    if (-not $Accelerators::Get.ContainsKey('HttpStatusCode')) {
        $Accelerators::Add('HttpStatusCode', [System.Net.HttpStatusCode])
    }
    class HttpResponseContext { [int]$StatusCode; [object]$Body }

    function Get-CIPPBaseline { param([switch]$ResolveIdentityLabels) }
    function Write-LogMessage { param($headers, $API, $message, $Sev) }
    . (Join-Path $BackendRoot 'Modules/CIPPHTTP/Public/Entrypoints/HTTP Functions/Tenant/Standards/Invoke-ListBaselines.ps1')
}

Describe 'Invoke-ListBaselines' {
    It 'lists baselines in alphabetical order of their names' {
        Mock Get-CIPPBaseline {
            foreach ($Name in 'Security Defaults', 'aaguidtest', 'Assessment - Identity', 'zz rollout', 'Assessment - Email') {
                [pscustomobject]@{ GUID = [guid]::NewGuid().ToString(); templateName = $Name }
            }
        }

        $Response = Invoke-ListBaselines -Request @{ Params = @{ CIPPEndpoint = 'ListBaselines' } }

        $Response.StatusCode | Should -Be 200
        @($Response.Body.templateName) | Should -Be @('aaguidtest', 'Assessment - Email', 'Assessment - Identity', 'Security Defaults', 'zz rollout')
    }

    It 'returns a list for a single baseline' {
        Mock Get-CIPPBaseline { [pscustomobject]@{ GUID = 'one'; templateName = 'Only' } }

        $Response = Invoke-ListBaselines -Request @{ Params = @{ CIPPEndpoint = 'ListBaselines' } }

        , $Response.Body | Should -BeOfType [object[]]
        $Response.Body.Count | Should -Be 1
    }
}
