BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    Add-Type -Path (Join-Path $RepoRoot 'Shared/CIPPSharp/bin/CIPPSharp.dll')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/SharingLinks/Get-CIPPSharingLinks.ps1')
    function Get-Tenants { param($TenantFilter, [switch]$IncludeErrors) @{ defaultDomainName = $TenantFilter } }
    function ConvertTo-CIPPODataFilterValue { param($Value, $Type) $Value }
    function Get-CippTable { param($tablename) @{ TableName = $tablename } }
    function Get-CIPPAzDataTableEntity {
        param($TableName, $Filter)
        @(
            @{ id = 'real'; linkScope = 'organization'; linkType = 'view'; roles = '["read"]' }
            @{ id = 'existing'; linkScope = 'existingAccess'; linkType = 'unknown'; roles = '["read"]' }
        )
    }
}

Describe 'Get-CIPPSharingLinks' {
    It 'drops cached "People with existing access" rows' {
        $Links = @(Get-CIPPSharingLinks -TenantFilter 'contoso.com')
        $Links.id | Should -Be @('real')
    }
}
