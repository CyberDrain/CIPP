# The SAM App Roles page stores tenants by domain, while the permission refresh passes the customer id.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    function Get-CIPPTable { param($TableName) @{ Context = $TableName } }
    function Get-CIPPAzDataTableEntity { param($Context) }
    function Get-Tenants { param($TenantFilter, [switch]$IncludeErrors) }
    function New-GraphBulkRequest { param($tenantid, $Requests, $AsApp, $NoAuthCheck) }
    function New-ExoRequest { param($cmdlet, $cmdParams, [switch]$Compliance, $tenantid, $useSystemMailbox, [switch]$AsApp) }
    function Write-LogMessage { param($API, $tenant, $tenantid, $message, $LogData, $sev) }
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Set-CIPPSAMAdminRoles.ps1')

    $script:CustomerId = '11111111-1111-1111-1111-111111111111'
}

Describe 'Set-CIPPSAMAdminRoles tenant selection' {
    BeforeEach {
        $script:StoredTenants = '[]'
        Mock Get-CIPPAzDataTableEntity {
            [pscustomobject]@{ Roles = '[{"value":"role-id","label":"Directory Readers"}]'; Tenants = $script:StoredTenants }
        }
        Mock Get-Tenants {
            [pscustomobject]@{ customerId = $script:CustomerId; defaultDomainName = 'contoso.com'; initialDomainName = 'contoso.onmicrosoft.com' }
        }
        Mock New-GraphBulkRequest {
            foreach ($Request in $Requests) {
                if ($Request.method -eq 'POST') { [pscustomobject]@{ id = $Request.id; status = 204 } }
                elseif ($Request.id -eq 'sp') { [pscustomobject]@{ id = 'sp'; body = [pscustomobject]@{ id = 'sp-id' } } }
            }
        }
    }

    It 'grants the roles when the tenant is selected as <Name>' -ForEach @(
        @{ Name = 'its default domain'; Stored = '[{"value":"contoso.com","label":"Contoso"}]' }
        @{ Name = 'the initial domain it had when saved'; Stored = '["contoso.onmicrosoft.com"]' }
        @{ Name = 'All Tenants'; Stored = '[{"value":"AllTenants","label":"*All Tenants"}]' }
        @{ Name = 'an empty list'; Stored = '[]' }
    ) {
        $script:StoredTenants = $Stored

        Set-CIPPSAMAdminRoles -TenantFilter $script:CustomerId | Should -Contain 'Added service principal to directory role Directory Readers'
    }

    It 'grants nothing when only another tenant is selected and this one is <Name>' -ForEach @(
        @{ Name = 'known'; Known = $true }
        @{ Name = 'not in the tenant list'; Known = $false }
    ) {
        $script:StoredTenants = '[{"value":"fabrikam.com","label":"Fabrikam"}]'
        if (-not $Known) { Mock Get-Tenants {} }

        Set-CIPPSAMAdminRoles -TenantFilter $script:CustomerId | Should -Be 'No SAM roles found or tenant not added to CIPP-SAM roles'
        Should -Invoke New-GraphBulkRequest -Times 0
    }
}
