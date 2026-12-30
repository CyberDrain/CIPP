# Regression tests for the scheduler tenant-authorization gap (INC-2026-003 Finding 3).
#
# A scheduled command's own tenant parameter (Tenant / TenantId, or an explicit TenantFilter in the
# stored Parameters) used to be persisted verbatim and executed with no authorization check against
# the caller's allowed-tenant scope. Only the picker's TenantFilter was authorized. This let a task
# created against tenant A carry a Parameters.Tenant of tenant B and run unchecked.
#
# Creation-time defense (this file): Add-CIPPScheduledTask strips any tenant-identifying parameter
# from the stored Parameters and logs at Error when the stored value pointed at a different tenant
# than the picked one. The authorized tenant is injected at execution instead (see the companion
# Push-ExecScheduledCommand.TenantCoercion.Tests.ps1).

BeforeAll {
    # Outside a request, as background callers run.
    function Get-CippRequestAllowedPermissions { }
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $FunctionPath = Join-Path $RepoRoot 'Modules/CIPPCore/Public/Add-CIPPScheduledTask.ps1'

    # Stubs so Mock has commands to replace.
    function Get-CIPPTable { param($TableName) }
    function Get-CIPPAzDataTableEntity { param($Context, $Filter, $Property) }
    function Add-CIPPAzDataTableEntity { param($Context, $Entity, [switch]$Force) }
    function Update-AzDataTableEntity { param($Context, $Entity, [switch]$Force) }
    function Add-CippQueueMessage { param($Cmdlet, $Parameters) }
    function Get-CIPPSchedulerBlockedCommands { @() }
    function Get-NormalizedError { param($Message) $Message }
    function Write-LogMessage { param($headers, $API, $message, $Sev, $tenant, $tenantid, $LogData) }
    function New-CIPPTaskDeltaQuery { param($Trigger, $TenantFilter, $PartitionKey) }

    function Resolve-CIPPCommand { param($Name) }

    . $FunctionPath

    # Capture what actually gets written to the ScheduledTasks table.
    $script:CapturedEntity = $null
    $script:LoggedErrors = [System.Collections.Generic.List[string]]::new()
}

Describe 'Add-CIPPScheduledTask tenant-parameter coercion' {
    BeforeEach {
        $script:CapturedEntity = $null
        $script:LoggedErrors = [System.Collections.Generic.List[string]]::new()
        Mock -CommandName Get-CIPPTable -MockWith { @{ Context = 'stub' } }
        Mock -CommandName Get-CIPPAzDataTableEntity -MockWith { $null }
        Mock -CommandName Add-CIPPAzDataTableEntity -MockWith { $script:CapturedEntity = $Entity }
        Mock -CommandName Update-AzDataTableEntity -MockWith { }
        Mock -CommandName Add-CippQueueMessage -MockWith { }
        Mock -CommandName Write-LogMessage -MockWith {
            if ($Sev -eq 'Error') { $script:LoggedErrors.Add([string]$message) }
        }
        Mock -CommandName Resolve-CIPPCommand -MockWith { [pscustomobject]@{ Name = $Name; ModuleName = 'CIPPCore' } }
    }

    It 'stores <Tenant> as given and logs <Logged>' -ForEach @(
        @{ Tenant = '11111111-1111-1111-1111-111111111111'; Logged = 'contoso.com' }
        # Not a tenant, such as a tenant group id
        @{ Tenant = '99999999-9999-9999-9999-999999999999'; Logged = '99999999-9999-9999-9999-999999999999' }
    ) {
        function Get-Tenants { param($TenantFilter) if ($TenantFilter -like '1111*') { [pscustomobject]@{ customerId = $TenantFilter; defaultDomainName = 'contoso.com' } } }
        $null = Add-CIPPScheduledTask -Task ([pscustomobject]@{ Name = 'Backup'; Command = 'New-CIPPBackup'; TenantFilter = $Tenant; Parameters = [pscustomobject]@{} })

        $script:CapturedEntity.Tenant | Should -Be $Tenant
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $message -like 'Added task*' -and $tenant -eq $Logged }
    }

    It 'strips a mismatched Tenant parameter so it is never persisted' {
        $Task = [pscustomobject]@{
            Name         = 'Evil cross-tenant task'
            Command      = 'Set-CIPPAuthenticationPolicy'
            TenantFilter = 'authorized.onmicrosoft.com'
            Parameters   = [pscustomobject]@{
                Tenant                 = 'victim.onmicrosoft.com'
                AuthenticationMethodId = 'SMS'
                Enabled                = $true
            }
        }

        Add-CIPPScheduledTask -Task $Task

        $script:CapturedEntity | Should -Not -BeNullOrEmpty
        $StoredParams = $script:CapturedEntity.Parameters | ConvertFrom-Json
        # The tenant-identifying key must be gone; the benign parameters survive.
        $StoredParams.PSObject.Properties.Name | Should -Not -Contain 'Tenant'
        $StoredParams.AuthenticationMethodId | Should -Be 'SMS'
        # The task's own tenant scope is still the authorized picker value.
        $script:CapturedEntity.Tenant | Should -Be 'authorized.onmicrosoft.com'
    }

    It 'logs an Error naming both tenants when the stored value points elsewhere' {
        $Task = [pscustomobject]@{
            Name         = 'Evil cross-tenant task'
            Command      = 'Set-CIPPAuthenticationPolicy'
            TenantFilter = 'authorized.onmicrosoft.com'
            Parameters   = [pscustomobject]@{
                Tenant                 = 'victim.onmicrosoft.com'
                AuthenticationMethodId = 'SMS'
                Enabled                = $true
            }
        }

        Add-CIPPScheduledTask -Task $Task

        $script:LoggedErrors.Count | Should -BeGreaterThan 0
        ($script:LoggedErrors -join "`n") | Should -Match 'victim\.onmicrosoft\.com'
        ($script:LoggedErrors -join "`n") | Should -Match 'authorized\.onmicrosoft\.com'
    }

    It 'strips a matching Tenant parameter silently (no Error) since execution re-injects it' {
        $Task = [pscustomobject]@{
            Name         = 'Legit task'
            Command      = 'Set-CIPPAuthenticationPolicy'
            TenantFilter = 'authorized.onmicrosoft.com'
            Parameters   = [pscustomobject]@{
                Tenant                 = 'authorized.onmicrosoft.com'
                AuthenticationMethodId = 'SMS'
                Enabled                = $true
            }
        }

        Add-CIPPScheduledTask -Task $Task

        $StoredParams = $script:CapturedEntity.Parameters | ConvertFrom-Json
        $StoredParams.PSObject.Properties.Name | Should -Not -Contain 'Tenant'
        $script:LoggedErrors.Count | Should -Be 0
    }

    It 'leaves non-tenant parameters untouched for a command with no tenant parameter' {
        function Get-CIPPHarmlessThing { param($Foo, $Bar) }
        Mock -CommandName Get-CIPPAzDataTableEntity -MockWith { $null }

        $Task = [pscustomobject]@{
            Name         = 'Harmless task'
            Command      = 'Get-CIPPHarmlessThing'
            TenantFilter = 'authorized.onmicrosoft.com'
            Parameters   = [pscustomobject]@{ Foo = 'a'; Bar = 'b' }
        }

        Add-CIPPScheduledTask -Task $Task

        $StoredParams = $script:CapturedEntity.Parameters | ConvertFrom-Json
        $StoredParams.Foo | Should -Be 'a'
        $StoredParams.Bar | Should -Be 'b'
        $script:LoggedErrors.Count | Should -Be 0
    }
}
