BeforeAll {
    $BackendRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    . (Join-Path $BackendRoot 'Modules/CIPPCore/Public/Entrypoints/Timer Functions/Start-AccountMonitorPoller.ps1')
    . (Join-Path $BackendRoot 'Modules/CIPPCore/Public/AccountMonitor/Get-CIPPAccountMonitorTenant.ps1')

    # Same stand-in for Craft's bridge as Start-CIPPOrchestrator.Craft.Tests.ps1
    if (-not ('Craft.Services.OrchestratorBridge' -as [type])) {
        Add-Type -TypeDefinition @'
namespace Craft.Services {
    public static class OrchestratorBridge {
        public static System.Collections.Generic.List<object[]> Calls = new System.Collections.Generic.List<object[]>();
        public static System.Collections.Generic.HashSet<string> ActiveNames = new System.Collections.Generic.HashSet<string>();
        public static bool IsRunActive(string name) { return ActiveNames.Contains(name); }
        public static void QueueOrchestrationFromFile(string name, string batchFilePath, int priority,
            string postExecFunctionName, string postExecParametersJson, string reference, string parentRunName,
            bool sequential, bool allowCollision, int maxConcurrency, bool stopOnFailure) {
            Calls.Add(new object[] { name, parentRunName, allowCollision, priority, sequential, maxConcurrency, stopOnFailure });
            System.IO.File.Delete(batchFilePath);
        }
    }
}
'@
    }

    function Get-CIPPTable { param($TableName) @{ Name = $TableName } }
    function Get-CIPPAzDataTableEntity { param($Name, $Filter) }
    function Get-Tenants { param([switch]$IncludeErrors) }
    function Expand-CIPPTenantGroups { param($TenantFilter) }
    function Start-CIPPOrchestrator { param($InputObject) }
    function Write-LogMessage { param($API, $tenant, $message, $LogData, $sev) }
    function Get-CippException { param($Exception) }

    $script:Entry = {
        param($Id, $Type, $Label, $Extra = @{})
        $Row = @{ RowKey = $Id; Type = $Type; Label = $Label; CaseLevel = 'High'; AlertDestinations = '["Email"]' }
        foreach ($Key in $Extra.Keys) { $Row[$Key] = $Extra[$Key] }
        [pscustomobject]$Row
    }
}

Describe 'Account Monitoring: which tenants are monitored, and with which settings' {
    BeforeEach {
        $script:Started = $null
        $script:Entries = @()
        $script:Members = @{ grpA = @('g2', 'g3'); grpB = @('g3') }
        Mock Get-CIPPAzDataTableEntity { $script:Entries }
        Mock Get-Tenants {
            [pscustomobject]@{ customerId = 'g1'; defaultDomainName = 'contoso.com' }
            [pscustomobject]@{ customerId = 'g2'; defaultDomainName = 'fabrikam.com' }
            [pscustomobject]@{ customerId = 'g3'; defaultDomainName = 'tailspin.com' }
        }
        Mock Expand-CIPPTenantGroups { foreach ($Id in $script:Members[[string]$TenantFilter[0].value]) { [pscustomobject]@{ addedFields = [pscustomobject]@{ customerId = $Id } } } }
        Mock Start-CIPPOrchestrator { $script:Started = $InputObject }
        Mock Write-LogMessage { }
        [Craft.Services.OrchestratorBridge]::ActiveNames.Clear()
    }

    It 'returns at once, reading nothing and logging nothing, while the last run is still going' {
        $script:Entries = @(& $script:Entry 'AllTenants' 'AllTenants' 'All Tenants')
        [void][Craft.Services.OrchestratorBridge]::ActiveNames.Add('AccountMonitorPoller')
        Start-AccountMonitorPoller

        Should -Invoke Get-CIPPAzDataTableEntity -Times 0 -Exactly
        Should -Invoke Get-Tenants -Times 0 -Exactly
        Should -Invoke Start-CIPPOrchestrator -Times 0 -Exactly
        Should -Invoke Write-LogMessage -Times 0 -Exactly
    }

    It 'monitors nothing until something is added' {
        Start-AccountMonitorPoller

        Should -Invoke Start-CIPPOrchestrator -Times 0 -Exactly
        Should -Invoke Get-Tenants -Times 0 -Exactly
    }

    It 'gives every tenant the All Tenants settings, one task each with both logs' {
        $script:Entries = @(& $script:Entry 'AllTenants' 'AllTenants' 'All Tenants')
        Start-AccountMonitorPoller

        $script:Started.AllowCollision | Should -BeFalse
        $script:Started.Priority | Should -Be 0
        @($script:Started.Batch.customerId) | Should -Be @('g1', 'g2', 'g3')
        @($script:Started.Batch[0].ContentTypes) | Should -Be @('Audit.AzureActiveDirectory', 'Audit.Exchange')
        $script:Started.Batch[0].TenantFilter | Should -Be 'contoso.com'
        $script:Started.Batch[0].Settings.CaseLevel | Should -Be 'High'
    }

    It 'lets a tenant''s own settings win over its group, and a group win over All Tenants' {
        $script:Entries = @(
            & $script:Entry 'AllTenants' 'AllTenants' 'All Tenants'
            & $script:Entry 'grpA' 'Group' 'Gold' @{ CaseLevel = 'Medium' }
            & $script:Entry 'g2' 'Tenant' 'Fabrikam' @{ CaseLevel = 'Low' }
        )
        $Covered = @(Get-CIPPAccountMonitorTenant)

        @($Covered.Source) | Should -Be @('AllTenants', 'Tenant', 'Group')
        @($Covered.Settings.CaseLevel) | Should -Be @('High', 'Low', 'Medium')
    }

    It 'does not monitor a tenant that two groups with settings both claim, and names the groups' {
        $script:Entries = @((& $script:Entry 'grpA' 'Group' 'Gold'), (& $script:Entry 'grpB' 'Group' 'Silver'))
        $Conflict = @(Get-CIPPAccountMonitorTenant).Where({ $_.Tenant.customerId -eq 'g3' })[0]
        $Conflict.Source | Should -Be 'Conflict'
        $Conflict.Settings | Should -BeNullOrEmpty
        @($Conflict.Groups) | Should -Be @('Gold', 'Silver')

        Start-AccountMonitorPoller
        @($script:Started.Batch.customerId) | Should -Be @('g2')
    }

    It 'resolves the conflict when the tenant gets its own settings' {
        $script:Entries = @((& $script:Entry 'grpA' 'Group' 'Gold'), (& $script:Entry 'grpB' 'Group' 'Silver'), (& $script:Entry 'g3' 'Tenant' 'Tailspin'))
        Start-AccountMonitorPoller

        @($script:Started.Batch.customerId) | Should -Be @('g2', 'g3')
    }

    It 'leaves out the tenants of an entry that is paused' {
        $script:Entries = @((& $script:Entry 'AllTenants' 'AllTenants' 'All Tenants' @{ Paused = $true }), (& $script:Entry 'g2' 'Tenant' 'Fabrikam'))
        Start-AccountMonitorPoller

        @($script:Started.Batch.customerId) | Should -Be @('g2')
    }
}
