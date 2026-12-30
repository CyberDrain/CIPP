# A tenant's offboarding defaults are saved by one endpoint and read by two: ListTenantDetails (Edit
# Tenant) and ListTenants (offboarding wizard). All three run here against one in-memory table.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    Add-Type -Path (Join-Path $RepoRoot 'Shared/CIPPSharp/bin/CIPPSharp.dll')
    class HttpResponseContext { [object]$StatusCode; [object]$Body }
    $Accelerators = [psobject].Assembly.GetType('System.Management.Automation.TypeAccelerators')
    if (-not $Accelerators::Get.ContainsKey('HttpStatusCode')) { $Accelerators::Add('HttpStatusCode', [System.Net.HttpStatusCode]) }

    function Get-Tenants {
        param($TenantFilter, [switch]$IncludeErrors, [switch]$SkipDomains)
        $Tenant = [pscustomobject]@{ customerId = 'tenant-1'; defaultDomainName = 'contoso.com'; initialDomainName = 'contoso.onmicrosoft.com'; displayName = 'Contoso' }
        if (-not $TenantFilter -or $TenantFilter -in @($Tenant.customerId, $Tenant.defaultDomainName, $Tenant.initialDomainName)) { $Tenant }
    }
    function Get-CIPPTable { param($TableName) @{ TableName = $TableName } }
    function Get-CIPPAzDataTableEntity {
        param($TableName, $Filter)
        $Test = [scriptblock]::Create(($Filter -replace '\b(PartitionKey|RowKey) eq ', '$$_.$1 -eq ' -replace ' or ', ' -or ' -replace ' and ', ' -and '))
        $script:Rows.Where($Test)
    }
    function Add-CIPPAzDataTableEntity {
        param($TableName, $Entity, [switch]$Force)
        $script:Rows = @($script:Rows.Where({ $_.PartitionKey -ne $Entity.PartitionKey -or $_.RowKey -ne $Entity.RowKey })) + [pscustomobject]$Entity
    }
    function Remove-CIPPAzDataTableEntity {
        param($TableName, $Entity, [switch]$Force)
        $script:Rows = @($script:Rows.Where({ $_.PartitionKey -ne $Entity.PartitionKey -or $_.RowKey -ne $Entity.RowKey }))
    }
    function Test-CIPPAccess { param($Request, [switch]$TenantList) 'AllTenants' }
    function Test-CippAllTenantsBlocked { $false }
    function Write-LogMessage { param($headers, $API, $message, $Sev, $LogData, $tenant) }

    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/ConvertTo-CIPPODataFilterValue.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Get-CIPPTenantLookup.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Get-CIPPTenantPartitionKey.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Get-TenantProperties.ps1')
    $Http = Join-Path $RepoRoot 'Modules/CIPPHTTP/Public/Entrypoints/HTTP Functions/Tenant/Administration/Tenant'
    foreach ($Name in @('Invoke-EditTenantOffboardingDefaults', 'Invoke-ListTenants')) {
        . ([ScriptBlock]::Create("using namespace System.Net`n" + (Get-Content -LiteralPath (Join-Path $Http "$Name.ps1") -Raw)))
    }

    function Save($Defaults) {
        $Body = @{ customerId = 'tenant-1'; offboardingDefaults = $Defaults } | ConvertTo-Json -Depth 5 | ConvertFrom-Json
        (Invoke-EditTenantOffboardingDefaults -Request ([pscustomobject]@{ Params = @{ CIPPEndpoint = 'Test' }; Headers = @{}; Query = @{}; Body = $Body })).StatusCode | Should -Be 200
    }
    # What Edit Tenant shows; the page asks by default domain
    function Get-EditorDefaults {
        $Json = (Get-TenantProperties -customerId 'contoso.com').OffboardingDefaults
        if ($Json) { $Json | ConvertFrom-Json }
    }
    # What the wizard applies
    function Get-WizardDefaults {
        $Response = Invoke-ListTenants -Request ([pscustomobject]@{ Params = @{ CIPPEndpoint = 'Test' }; Headers = @{}; Query = @{ IncludeTenantDefaults = 'true' }; Body = $null })
        $Response.StatusCode | Should -Be 200
        @($Response.Body)[0].offboardingDefaults
    }
}

Describe 'Tenant offboarding defaults' {
    BeforeEach { $script:Rows = @() }

    It 'reports no defaults when none are saved' {
        Get-EditorDefaults | Should -BeNullOrEmpty
        Get-WizardDefaults | Should -BeNullOrEmpty
    }

    It 'keeps defaults with every option off, distinct from none saved' {
        Save @{ ConvertToShared = $false; RemoveLicenses = $false }
        (Get-EditorDefaults).ConvertToShared | Should -BeExactly $false
        (Get-WizardDefaults).ConvertToShared | Should -BeExactly $false
    }

    It 'removes the defaults when null is sent' {
        Save @{ ConvertToShared = $false }
        Save $null
        Get-EditorDefaults | Should -BeNullOrEmpty
        Get-WizardDefaults | Should -BeNullOrEmpty
    }

    It 'shows and applies defaults saved under <Key>' -ForEach @(
        @{ Key = 'contoso.com' }
        @{ Key = 'contoso.onmicrosoft.com' }
    ) {
        $script:Rows = @([pscustomobject]@{ PartitionKey = $Key; RowKey = 'OffboardingDefaults'; Value = '{"ConvertToShared":true}' })
        (Get-EditorDefaults).ConvertToShared | Should -BeExactly $true
        (Get-WizardDefaults).ConvertToShared | Should -BeExactly $true
    }

    It 'shows and applies the new save over defaults saved under <Key>, and clears both' -ForEach @(
        @{ Key = 'contoso.com' }
        @{ Key = 'contoso.onmicrosoft.com' }
    ) {
        $script:Rows = @([pscustomobject]@{ PartitionKey = $Key; RowKey = 'OffboardingDefaults'; Value = '{"ConvertToShared":true}' })
        Save @{ ConvertToShared = $false }
        (Get-EditorDefaults).ConvertToShared | Should -BeExactly $false
        (Get-WizardDefaults).ConvertToShared | Should -BeExactly $false
        Save $null
        Get-EditorDefaults | Should -BeNullOrEmpty
        Get-WizardDefaults | Should -BeNullOrEmpty
    }
}
