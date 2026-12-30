# StartDate, EndDate and RelativeTime must never reach the table filter as raw request text.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $FunctionPath = Get-ChildItem -Path (Join-Path $RepoRoot 'Modules') -Recurse -Filter 'Invoke-ListAuditLogs.ps1' -File | Select-Object -First 1 -ExpandProperty FullName
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/ConvertTo-CIPPODataFilterValue.ps1')

    class HttpResponseContext {
        [int]$StatusCode
        [object]$Body
    }
    $Accelerators = [PSObject].Assembly.GetType('System.Management.Automation.TypeAccelerators')
    if (-not ('HttpStatusCode' -as [type])) { $Accelerators::Add('HttpStatusCode', [System.Net.HttpStatusCode]) }

    function Get-CIPPTable { param($TableName) }
    function Get-CIPPAzDataTableEntity { param($Context, $Filter, $First) }
    function Get-Tenants { param([switch]$IncludeErrors) }

    . $FunctionPath

    $script:Injection = "2025-06-01T00:00:00Z' or Tenant ne '"
}

Describe 'Invoke-ListAuditLogs date filters' {
    BeforeEach {
        Mock Get-CIPPTable { @{ Context = 'ctx' } }
        Mock Get-CIPPAzDataTableEntity { @() }
        Mock Get-Tenants { @([pscustomobject]@{ defaultDomainName = 'contoso.onmicrosoft.com' }) }
    }

    It 'returns 400 for a quote in StartDate with <Name>' -ForEach @(
        @{ Name = 'manualPagination'; Extra = @{ manualPagination = $true } }
        @{ Name = 'no pagination'; Extra = @{} }
        @{ Name = 'a RelativeTime that does not match'; Extra = @{ RelativeTime = 'week'; manualPagination = $true } }
        @{ Name = 'the quote in EndDate instead'; Extra = @{ StartDate = '2025-06-01T00:00:00Z'; EndDate = "2025-06-02T00:00:00Z' or Tenant ne '" } }
    ) {
        $Query = @{ tenantFilter = 'contoso.onmicrosoft.com'; StartDate = $script:Injection }
        foreach ($Key in $Extra.Keys) { $Query[$Key] = $Extra[$Key] }

        $Response = Invoke-ListAuditLogs -Request ([pscustomobject]@{ Query = $Query })

        $Response.StatusCode | Should -Be 400
        Should -Invoke Get-CIPPAzDataTableEntity -Times 0 -Exactly
    }

    It 'builds the filter from the parsed dates with <Name>' -ForEach @(
        @{ Name = 'manualPagination'; Extra = @{ manualPagination = $true } }
        @{ Name = 'no pagination'; Extra = @{} }
    ) {
        $Query = @{ tenantFilter = 'contoso.onmicrosoft.com'; StartDate = '2025-06-01T00:00:00Z'; EndDate = '1748908800' }
        foreach ($Key in $Extra.Keys) { $Query[$Key] = $Extra[$Key] }

        $Response = Invoke-ListAuditLogs -Request ([pscustomobject]@{ Query = $Query })

        $Response.StatusCode | Should -Be 200
        Should -Invoke Get-CIPPAzDataTableEntity -Times 1 -Exactly -ParameterFilter {
            $Filter -match "Tenant eq 'contoso\.onmicrosoft\.com' and Timestamp ge datetime'\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ' and Timestamp le datetime'2025-06-03T00:00:00Z'$"
        }
    }

    It 'ignores StartDate when RelativeTime is valid' {
        $Response = Invoke-ListAuditLogs -Request ([pscustomobject]@{ Query = @{ tenantFilter = 'contoso.onmicrosoft.com'; StartDate = $script:Injection; RelativeTime = '7d' } })

        $Response.StatusCode | Should -Be 200
        Should -Invoke Get-CIPPAzDataTableEntity -Times 1 -Exactly -ParameterFilter {
            $Filter -match "^Tenant eq 'contoso\.onmicrosoft\.com' and Timestamp ge datetime'\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ' and Timestamp le datetime'\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ'$"
        }
    }
}
