BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $FunctionPath = Get-ChildItem -Path (Join-Path $RepoRoot 'Modules') -Recurse -Filter 'Invoke-ExecBreachSearch.ps1' -File | Select-Object -First 1 -ExpandProperty FullName

    class HttpResponseContext {
        [object]$StatusCode
        [object]$Body
    }
    $Accelerators = [psobject].Assembly.GetType('System.Management.Automation.TypeAccelerators')
    if (-not $Accelerators::Get.ContainsKey('HttpStatusCode')) {
        $Accelerators::Add('HttpStatusCode', [System.Net.HttpStatusCode])
    }

    function New-BreachTenantSearch { param($TenantFilter) }
    function Write-LogMessage { param($headers, $API, $tenant, $message, $Sev, $LogData) }
    function Get-CippException { param($Exception) @{ NormalizedError = $Exception.Exception.Message } }
    function Get-CippErrorStatusCode { param($ErrorRecord) [System.Net.HttpStatusCode]::InternalServerError }

    . $FunctionPath

    function New-BreachRequest { param($TenantFilter) [pscustomobject]@{ Headers = @{}; Body = [pscustomobject]@{ tenantFilter = $TenantFilter } } }
}

Describe 'Invoke-ExecBreachSearch' {
    BeforeEach {
        Mock Write-LogMessage { }
        Mock New-BreachTenantSearch { @([pscustomobject]@{ email = 'ada@contoso.com' }) }
    }

    It 'refuses <Name> with 400 before searching' -TestCases @(
        @{ Name = 'All Tenants'; Tenant = 'AllTenants' }
        @{ Name = 'no tenant'; Tenant = $null }
    ) {
        $Response = Invoke-ExecBreachSearch -Request (New-BreachRequest -TenantFilter $Tenant)
        $Response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::BadRequest)
        $Response.Body.Results | Should -Be 'Select a single tenant to run a breach check.'
        Should -Invoke New-BreachTenantSearch -Times 0 -Exactly
    }

    It 'returns only the response for a single tenant' {
        $Response = @(Invoke-ExecBreachSearch -Request (New-BreachRequest -TenantFilter 'contoso.com'))
        $Response.Count | Should -Be 1
        $Response[0].StatusCode | Should -Be ([System.Net.HttpStatusCode]::OK)
        Should -Invoke New-BreachTenantSearch -Times 1 -Exactly -ParameterFilter { $TenantFilter -eq 'contoso.com' }
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $Sev -eq 'Info' }
    }

    It 'returns 500 and logs when the search fails' {
        Mock New-BreachTenantSearch { throw 'HIBP unavailable' }
        $Response = Invoke-ExecBreachSearch -Request (New-BreachRequest -TenantFilter 'contoso.com')
        $Response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::InternalServerError)
        $Response.Body.Results | Should -BeLike '*HIBP unavailable*'
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $Sev -eq 'Error' }
    }
}
