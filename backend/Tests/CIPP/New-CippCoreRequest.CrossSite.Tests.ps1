# A browser on another site must not be able to call the API with the signed-in user's session cookie.

BeforeAll {
    if (-not ('Microsoft.Azure.Functions.PowerShellWorker.HttpResponseContext' -as [type])) {
        Add-Type -TypeDefinition 'namespace Microsoft.Azure.Functions.PowerShellWorker { public class HttpResponseContext { public object StatusCode { get; set; } public object Body { get; set; } } }'
    }

    $script:BackendRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $null = New-Module -Name CrossSiteCore -ArgumentList (Join-Path $script:BackendRoot 'Modules/CIPPCore/Public') -ScriptBlock {
        param($Root)
        function Initialize-CippRequestContext {}
        function Set-CippUserAgentContext { param($Headers) }
        function Get-CIPPFeatureFlag { @() }
        function Write-LogMessage { param($headers, $API, $tenant, $message, $Sev, $LogData) }
        function Measure-CippTask { param($TaskName, $Metadata, $Script) & $Script }
        function Test-CIPPAccess {
            param($Request, [switch]$TenantList, [switch]$GroupList, [switch]$GroupsByTenant)
            if ($TenantList) { return 'AllTenants' }
            if ($GroupList) { return 'AllGroups' }
            if ($GroupsByTenant) { return $false }
            $true
        }
        $script:CippAllowedTenantsStorage = [pscustomobject]@{ Value = $null }
        $script:CippAllowedGroupsStorage = [pscustomobject]@{ Value = $null }
        $script:CippGroupsVisibleByTenantStorage = [pscustomobject]@{ Value = $null }
        . (Join-Path $Root 'Entrypoints/HTTP Functions/New-CippCoreRequest.ps1')
        . (Join-Path $Root 'Get-CippErrorStatusCode.ps1')
        Export-ModuleMember -Function New-CippCoreRequest
    }
    $null = New-Module -Name CrossSiteHttp -ScriptBlock {
        $script:Calls = 0
        function Get-TestCalls { $script:Calls }
        function Invoke-ExecThing { param($Request, $TriggerMetadata) $script:Calls++; @{ StatusCode = 200; Body = 'ran' } }
        function Invoke-PublicThing { param($Request, $TriggerMetadata) $script:Calls++; @{ StatusCode = 200; Body = 'ran' } }
        Export-ModuleMember -Function Invoke-*, Get-TestCalls
    }

    function Send-Request($Endpoint, $Headers) {
        New-CippCoreRequest -Request ([pscustomobject]@{ Params = @{ CIPPEndpoint = $Endpoint }; Headers = $Headers; Query = @{}; Body = $null; Method = 'GET' }) -TriggerMetadata @{}
    }
}

AfterAll {
    Remove-Module CrossSiteCore, CrossSiteHttp -Force -ErrorAction SilentlyContinue
}

Describe 'New-CippCoreRequest cross-site requests' {
    It 'refuses a <Site> browser request without running the endpoint' -ForEach @(
        @{ Site = 'cross-site' }
        @{ Site = 'same-site' }
    ) {
        $Before = Get-TestCalls
        $Response = Send-Request 'ExecThing' @{ 'Sec-Fetch-Site' = $Site; Referer = 'https://attacker.example/' }
        [int]$Response.StatusCode | Should -Be 403
        Get-TestCalls | Should -Be $Before
    }

    It 'runs a request that is <Case>' -ForEach @(
        @{ Case = 'from the CIPP frontend'; Headers = @{ 'Sec-Fetch-Site' = 'same-origin' } }
        @{ Case = 'typed into the address bar'; Headers = @{ 'Sec-Fetch-Site' = 'none' } }
        @{ Case = 'from an API client'; Headers = @{} }
    ) {
        $Before = Get-TestCalls
        $Response = Send-Request 'ExecThing' $Headers
        [int]$Response.StatusCode | Should -Be 200
        Get-TestCalls | Should -Be ($Before + 1)
    }

    It 'still serves Public endpoints to other sites' {
        $Response = Send-Request 'PublicThing' @{ 'Sec-Fetch-Site' = 'cross-site' }
        [int]$Response.StatusCode | Should -Be 200
    }
}

Describe 'Invoke-ExecSSOSetup redirect URIs' {
    It 'does not read the redirect URI from the request' {
        $Source = Get-Content -Raw (Join-Path $script:BackendRoot 'Modules/CIPPHTTP/Public/Entrypoints/HTTP Functions/CIPP/Setup/Invoke-ExecSSOSetup.ps1')
        $Source | Should -Not -Match '(?i)Headers\.(origin|referer)|Body\.targetUrl'
    }
}
