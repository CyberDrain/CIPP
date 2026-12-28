# Without a Type the endpoint lists stored searches; it must only return the requested tenant's.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $FunctionPath = Get-ChildItem -Path (Join-Path $RepoRoot 'Modules') -Recurse -Filter 'Invoke-ListAuditLogSearches.ps1' -File | Select-Object -First 1 -ExpandProperty FullName
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/ConvertTo-CIPPODataFilterValue.ps1')

    class HttpResponseContext {
        [int]$StatusCode
        [object]$Body
    }
    $Accelerators = [PSObject].Assembly.GetType('System.Management.Automation.TypeAccelerators')
    if (-not ('HttpStatusCode' -as [type])) { $Accelerators::Add('HttpStatusCode', [System.Net.HttpStatusCode]) }

    function Get-CIPPTable { param($TableName) }
    function Get-CIPPAzDataTableEntity { param($Context, $Filter) }

    . $FunctionPath
}

Describe 'Invoke-ListAuditLogSearches' {
    BeforeEach {
        Mock Get-CIPPTable { @{ Context = 'ctx' } }
        Mock Get-CIPPAzDataTableEntity { @() }
    }

    It 'filters stored searches on the requested tenant' {
        $null = Invoke-ListAuditLogSearches -Request ([pscustomobject]@{ Query = @{ tenantFilter = "o'brien.onmicrosoft.com" } })
        Should -Invoke Get-CIPPAzDataTableEntity -Times 1 -ParameterFilter {
            $Filter -match "^PartitionKey eq 'Search' and Tenant eq 'o''brien\.onmicrosoft\.com' and StartTime ge datetime'"
        }
    }
}
