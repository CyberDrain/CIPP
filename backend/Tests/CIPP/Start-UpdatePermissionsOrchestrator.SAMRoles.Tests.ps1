BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    function Get-Tenants { param([switch]$IncludeAll) }
    function Get-CIPPPartnerTenant { }
    function Get-CIPPTable { param($TableName) @{ Context = $TableName } }
    function Get-CIPPAzDataTableEntity { param($Context) }
    function Get-CIPPSamPermissions { }
    function New-CippQueueEntry { param($Name, $TotalTasks) }
    function Start-CIPPOrchestrator { param($InputObject) }
    function Write-LogMessage { param($API, $tenant, $message, $Sev, $LogData) }
    function Get-CippException { param($Exception) }
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Entrypoints/Orchestrator Functions/Start-UpdatePermissionsOrchestrator.ps1')

    $script:OriginalTenantId = $env:TenantID
    $script:OriginalApplicationId = $env:ApplicationID
    $env:TenantID = '22222222-2222-2222-2222-222222222222'
    $env:ApplicationID = 'app-id'
    $script:ContosoId = '11111111-1111-1111-1111-111111111111'
}

AfterAll {
    $env:TenantID = $script:OriginalTenantId
    $env:ApplicationID = $script:OriginalApplicationId
}

Describe 'Start-UpdatePermissionsOrchestrator after the SAM roles are saved' {
    BeforeEach {
        $script:StoredTenants = '[]'
        Mock Get-Tenants {
            [pscustomobject]@{ customerId = $script:ContosoId; defaultDomainName = 'contoso.com'; initialDomainName = 'contoso.onmicrosoft.com'; Excluded = $false }
            [pscustomobject]@{ customerId = $env:TenantID; defaultDomainName = 'fabrikam.com'; initialDomainName = 'fabrikam.onmicrosoft.com'; Excluded = $false }
        }
        Mock Get-CIPPAzDataTableEntity {
            if ($Context -eq 'SAMRoles') {
                [pscustomobject]@{ Timestamp = [datetimeoffset]::Now; Tenants = $script:StoredTenants }
            } else {
                foreach ($Id in $script:ContosoId, $env:TenantID) {
                    [pscustomobject]@{ Tenant = $Id; applicationId = 'app-id'; LastStatus = 'Success'; Timestamp = [datetimeoffset]::Now.AddHours(-2) }
                }
            }
        }
        Mock Get-CIPPSamPermissions { [pscustomobject]@{ Timestamp = [datetime]::Now.AddDays(-30) } }
        Mock New-CippQueueEntry { [pscustomobject]@{ RowKey = 'queue' } }
        Mock Start-CIPPOrchestrator { 'instance' }
    }

    It 'refreshes <Expected> when the saved tenants are <Stored>' -ForEach @(
        @{ Stored = '[{"value":"contoso.com","label":"Contoso"}]'; Expected = @('contoso.com') }
        @{ Stored = '["contoso.onmicrosoft.com"]'; Expected = @('contoso.com') }
        @{ Stored = '["11111111-1111-1111-1111-111111111111"]'; Expected = @('contoso.com') }
        @{ Stored = '[{"value":"AllTenants","label":"*All Tenants"}]'; Expected = @('contoso.com', 'fabrikam.com') }
        @{ Stored = '[]'; Expected = @('contoso.com', 'fabrikam.com') }
    ) {
        $script:StoredTenants = $Stored

        Start-UpdatePermissionsOrchestrator | Should -Be 'instance'
        Should -Invoke Start-CIPPOrchestrator -Times 1 -ParameterFilter {
            -not (Compare-Object @($InputObject.Batch.defaultDomainName) $Expected)
        }
    }

    It 'refreshes nothing when only another tenant is saved' {
        $script:StoredTenants = '[{"value":"other.com","label":"Other"}]'

        Start-UpdatePermissionsOrchestrator | Should -BeNullOrEmpty
        Should -Invoke Start-CIPPOrchestrator -Times 0
    }
}
