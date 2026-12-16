BeforeAll {
    $BackendRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    . (Join-Path $BackendRoot 'Modules/CIPPCore/Public/Entrypoints/Timer Functions/Start-AccountMonitorPoller.ps1')
    . (Join-Path $BackendRoot 'Modules/CIPPCore/Public/Get-CIPPTenantLookup.ps1')
    . (Join-Path $BackendRoot 'Modules/CIPPCore/Public/AccountMonitor/Get-CIPPAccountMonitorTenant.ps1')
    . (Join-Path $BackendRoot 'Modules/CIPPCore/Public/Get-CIPPTenantPartitionKey.ps1')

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
}

Describe 'Start-AccountMonitorPoller' {
    BeforeEach {
        $script:Started = $null
        $script:Config = $null
        Mock Get-CIPPAzDataTableEntity { $script:Config }
        Mock Get-Tenants {
            [pscustomobject]@{ customerId = 'g1'; defaultDomainName = 'contoso.com'; initialDomainName = 'contoso.onmicrosoft.com' }
            [pscustomobject]@{ customerId = 'g2'; defaultDomainName = 'fabrikam.com'; initialDomainName = 'fabrikam.onmicrosoft.com' }
        }
        Mock Expand-CIPPTenantGroups { $TenantFilter }
        Mock Start-CIPPOrchestrator { $script:Started = $InputObject }
        Mock Write-LogMessage { }
        [Craft.Services.OrchestratorBridge]::ActiveNames.Clear()
    }

    It 'returns at once, reading nothing and logging nothing, while the last run is still going' {
        $script:Config = [pscustomobject]@{ IncludedTenants = '[{"value":"AllTenants"}]' }
        [void][Craft.Services.OrchestratorBridge]::ActiveNames.Add('AccountMonitorPoller')
        Start-AccountMonitorPoller

        Should -Invoke Get-CIPPAzDataTableEntity -Times 0 -Exactly
        Should -Invoke Get-Tenants -Times 0 -Exactly
        Should -Invoke Start-CIPPOrchestrator -Times 0 -Exactly
        Should -Invoke Write-LogMessage -Times 0 -Exactly
    }

    It 'does nothing until tenants are included' {
        Start-AccountMonitorPoller

        Should -Invoke Start-CIPPOrchestrator -Times 0 -Exactly
        Should -Invoke Get-Tenants -Times 0 -Exactly
    }

    It 'queues one task with both content types for an included tenant, keyed by customerId' {
        $script:Config = [pscustomobject]@{ IncludedTenants = '[{"value":"contoso.com"},{"value":"g1"}]' }
        Start-AccountMonitorPoller

        $script:Started.AllowCollision | Should -BeFalse
        @($script:Started.Batch).Count | Should -Be 1
        @($script:Started.Batch[0].ContentTypes) | Should -Be @('Audit.AzureActiveDirectory', 'Audit.Exchange')
        @($script:Started.Batch.customerId | Select-Object -Unique) | Should -Be @('g1')
        $script:Started.Batch[0].TenantFilter | Should -Be 'contoso.com'
        $script:Started.Batch[0].FunctionName | Should -Be 'AccountMonitorFeed'
    }

    It 'leaves excluded tenants out of All Tenants' {
        $script:Config = [pscustomobject]@{ IncludedTenants = '[{"value":"AllTenants"}]'; ExcludedTenants = '[{"value":"fabrikam.com"}]' }
        Start-AccountMonitorPoller

        @($script:Started.Batch.customerId | Select-Object -Unique) | Should -Be @('g1')
    }

    It 'does not start a run when every included tenant is excluded or unknown' {
        $script:Config = [pscustomobject]@{ IncludedTenants = '[{"value":"contoso.com"},{"value":"gone.com"}]'; ExcludedTenants = '[{"value":"g1"}]' }
        Start-AccountMonitorPoller

        Should -Invoke Start-CIPPOrchestrator -Times 0 -Exactly
    }
}
