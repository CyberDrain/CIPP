BeforeAll {
    $BackendRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    function Get-CIPPBaselineWorkItems { param($TenantFilter, $StandardName, $TemplateId) }
    function Select-CippAllowedTenantData { param([Parameter(ValueFromPipeline)]$InputObject, $TenantProperty) process { $InputObject } }
    function Get-TenantGroups { }
    function Set-CippBaselineRunContext { param($RunId) }
    function New-CippQueueEntry { param($Name, $Reference, $TotalTasks) [pscustomobject]@{ RowKey = 'queue-1' } }
    function Start-CIPPOrchestrator { param($InputObject) }
    function Write-LogMessage { param($API, $message, $Sev) }
    . (Join-Path $BackendRoot 'Modules/CIPPCore/Public/Entrypoints/Orchestrator Functions/Start-CIPPBaselineOrchestrator.ps1')

    function New-WorkItem($Tenant, $Standard) {
        [pscustomobject]@{ TenantFilter = $Tenant; Standard = $Standard; BaseName = ($Standard -split '#')[0] }
    }
}

Describe 'Start-CIPPBaselineOrchestrator' {
    BeforeEach {
        Mock Start-CIPPOrchestrator { }
        Mock Get-CIPPBaselineWorkItems {
            New-WorkItem 'contoso.com' 'ConditionalAccessTemplate#a'
            New-WorkItem 'contoso.com' 'ConditionalAccessTemplate#b'
            New-WorkItem 'fabrikam.com' 'ConditionalAccessTemplate#a'
            New-WorkItem 'contoso.com' 'DisableGuests'
        }
    }

    It 'deploys CA templates one at a time per tenant, without collisions, beside the main run' {
        Start-CIPPBaselineOrchestrator -TenantFilter 'contoso.com' -Mode 'oneoff' -TriggeredBy 'tester' -Force | Should -Be 4

        Should -Invoke Start-CIPPOrchestrator -Times 3
        Should -Invoke Start-CIPPOrchestrator -Times 1 -ParameterFilter {
            $InputObject.OrchestratorName -eq 'BaselineRun_oneoff' -and @($InputObject.Batch).Count -eq 1 -and $InputObject.Batch[0].Item.Standard -eq 'DisableGuests' -and -not $InputObject.MaxConcurrency
        }
        Should -Invoke Start-CIPPOrchestrator -Times 1 -ParameterFilter {
            $InputObject.OrchestratorName -eq 'BaselineCA_contoso.com' -and @($InputObject.Batch).Count -eq 2 -and
            $InputObject.MaxConcurrency -eq 1 -and $InputObject.AllowCollision -eq $false -and $InputObject.PostExecution.FunctionName -eq 'CIPPBaselineCacheRefresh'
        }
        Should -Invoke Start-CIPPOrchestrator -Times 1 -ParameterFilter {
            $InputObject.OrchestratorName -eq 'BaselineCA_fabrikam.com' -and @($InputObject.Batch).Count -eq 1 -and $InputObject.MaxConcurrency -eq 1
        }
    }

    It 'skips the main run when only CA templates are queued' {
        Mock Get-CIPPBaselineWorkItems { New-WorkItem 'contoso.com' 'ConditionalAccessTemplate#a' }
        Start-CIPPBaselineOrchestrator -TenantFilter 'contoso.com' -Mode 'oneoff' -TriggeredBy 'tester' -Force | Should -Be 1
        Should -Invoke Start-CIPPOrchestrator -Times 1 -ParameterFilter { $InputObject.OrchestratorName -eq 'BaselineCA_contoso.com' }
    }

    It 'returns the count and the queue id with -PassThru' {
        $Run = Start-CIPPBaselineOrchestrator -TenantFilter 'contoso.com' -Mode 'compare' -TriggeredBy 'tester' -PassThru
        $Run.Queued | Should -Be 4
        $Run.QueueId | Should -Be 'queue-1'
    }

    It 'returns zero and no queue id with -PassThru when nothing resolves' {
        Mock Get-CIPPBaselineWorkItems { }
        $Run = Start-CIPPBaselineOrchestrator -TenantFilter 'contoso.com' -Mode 'compare' -TriggeredBy 'tester' -PassThru
        $Run.Queued | Should -Be 0
        $Run.QueueId | Should -BeNullOrEmpty
        Should -Invoke Start-CIPPOrchestrator -Times 0
    }

    It 'returns the same shape with -PassThru when the scheduled run is skipped' {
        $Run = Start-CIPPBaselineOrchestrator -PassThru
        $Run.Queued | Should -Be 0
        $Run.QueueId | Should -BeNullOrEmpty
        Should -Invoke Start-CIPPOrchestrator -Times 0
    }

    It 'keeps a compare in one run' {
        Start-CIPPBaselineOrchestrator -TenantFilter 'contoso.com' -Mode 'compare' -TriggeredBy 'tester' -Force | Should -Be 4
        Should -Invoke Start-CIPPOrchestrator -Times 1 -ParameterFilter { $InputObject.OrchestratorName -eq 'BaselineRun_compare' -and @($InputObject.Batch).Count -eq 4 }
    }

    It 'gives only the first item of each tenant that tenant''s check count' {
        Mock Start-CIPPOrchestrator { $script:Batch = $InputObject.Batch }
        $null = Start-CIPPBaselineOrchestrator -Mode 'compare' -TriggeredBy 'tester'
        @(foreach ($Entry in $script:Batch) { "$($Entry.RunCheckCount)" }) | Should -Be @('3', '', '1', '')
    }
}

Describe 'Start-CIPPBaselineOrchestrator prerequisites first' {
    BeforeEach {
        $script:Runs = [System.Collections.Generic.List[object]]::new()
        Mock Start-CIPPOrchestrator { $script:Runs.Add($InputObject) }
        Mock New-CippQueueEntry { [pscustomobject]@{ RowKey = 'queue-1' } }
        Mock Write-LogMessage { }
        Mock Get-CIPPBaselineWorkItems {
            New-WorkItem 'contoso.com' 'GroupTemplate#a'
            New-WorkItem 'contoso.com' 'DisableGuests'
            New-WorkItem 'contoso.com' 'ConditionalAccessTemplate#a'
            New-WorkItem 'fabrikam.com' 'IntuneTemplate#a'
            New-WorkItem 'fabrikam.com' 'AudienceTemplate#a'
            New-WorkItem 'fabrikam.com' 'AssignmentFilterTemplate#a'
            New-WorkItem 'northwind.com' 'DisableGuests'
        }
    }

    It 'deploys groups, audiences and assignment filters first and hands the rest only its tenants' {
        Start-CIPPBaselineOrchestrator -Mode 'run' -TriggeredBy 'tester' | Should -Be 7

        $script:Runs.Count | Should -Be 1
        $script:Runs[0].OrchestratorName | Should -Be 'BaselineRun_run_Prerequisites'
        @($script:Runs[0].Batch.ForEach({ $_.Item.Standard })) | Should -Be @('GroupTemplate#a', 'AudienceTemplate#a', 'AssignmentFilterTemplate#a')
        @($script:Runs[0].Batch.ForEach({ "$($_.RunCheckCount)" })) | Should -Be @('3', '3', '')
        $Next = $script:Runs[0].PostExecution.Parameters.Next
        $Next.QueueId | Should -Be 'queue-1'
        $Next.RunId | Should -Be $script:Runs[0].PostExecution.Parameters.RunId
        @($Next.TenantFilter) | Should -Be @('contoso.com', 'fabrikam.com', 'northwind.com')
    }

    It 'runs everything else in the same run and queue afterwards' {
        Start-CIPPBaselineOrchestrator -Mode 'run' -TriggeredBy 'tester' -AfterPrerequisites -RunId 'run-1' -QueueId 'queue-1' | Should -Be 4

        @($script:Runs.OrchestratorName | Sort-Object) | Should -Be @('BaselineCA_contoso.com', 'BaselineRun_run')
        $Main = $script:Runs.Where({ $_.OrchestratorName -eq 'BaselineRun_run' })[0]
        @($Main.Batch.ForEach({ $_.Item.Standard })) | Should -Be @('DisableGuests', 'IntuneTemplate#a', 'DisableGuests')
        @($Main.Batch.ForEach({ "$($_.RunCheckCount)" })) | Should -Be @('', '', '1')
        foreach ($Run in $script:Runs) {
            $Run.Batch[0].RunId | Should -Be 'run-1'
            $Run.Batch[0].QueueId | Should -Be 'queue-1'
            $Run.PostExecution.Parameters.Next | Should -BeNullOrEmpty
        }
        Should -Invoke New-CippQueueEntry -Times 0 -Exactly
        Should -Invoke Write-LogMessage -Times 0 -Exactly
    }

    It 'runs only prerequisites as one ordinary run' {
        Mock Get-CIPPBaselineWorkItems { New-WorkItem 'contoso.com' 'GroupTemplate#a' }
        $null = Start-CIPPBaselineOrchestrator -Mode 'run' -TriggeredBy 'tester'
        $script:Runs[0].OrchestratorName | Should -Be 'BaselineRun_run'
        $script:Runs[0].PostExecution.Parameters.Next | Should -BeNullOrEmpty
    }

    It 'keeps a compare in one wave' {
        Start-CIPPBaselineOrchestrator -Mode 'compare' -TriggeredBy 'tester' | Should -Be 7
        $script:Runs.Count | Should -Be 1
        $script:Runs[0].OrchestratorName | Should -Be 'BaselineRun_compare'
        $script:Runs[0].PostExecution.Parameters.Next | Should -BeNullOrEmpty
    }

    It 'does nothing when the rest no longer resolves' {
        Mock Get-CIPPBaselineWorkItems { New-WorkItem 'contoso.com' 'GroupTemplate#a' }
        Start-CIPPBaselineOrchestrator -Mode 'run' -TriggeredBy 'tester' -AfterPrerequisites -RunId 'run-1' -QueueId 'queue-1' | Should -Be 0
        $script:Runs.Count | Should -Be 0
    }
}

Describe 'Start-CIPPBaselineOrchestrator repeated manual runs' {
    BeforeAll {
        # Same stand-in for Craft's bridge as Start-TimerRuns.Collision.Tests.ps1.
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
    }
    BeforeEach {
        $script:PreviousCippNg = $env:CIPPNG
        $env:CIPPNG = 'true'
        [Craft.Services.OrchestratorBridge]::ActiveNames.Clear()
        $script:Names = [System.Collections.Generic.List[object]]::new()
        Mock Start-CIPPOrchestrator { $script:Names.Add($InputObject) }
        Mock Get-CIPPBaselineWorkItems { New-WorkItem 'contoso.com' 'DisableGuests'; New-WorkItem 'fabrikam.com' 'DisableGuests' }
    }
    AfterEach { $env:CIPPNG = $script:PreviousCippNg }

    It 'refuses the same manual run while it is still going, and names a different scope differently' {
        $null = Start-CIPPBaselineOrchestrator -Mode 'oneoff' -StandardName 'DisableGuests' -TriggeredBy 'tester' -Force
        $RunName = $script:Names[0].OrchestratorName
        $RunName | Should -Match '^BaselineRun_oneoff_[0-9A-F]{16}$'
        $script:Names[0].AllowCollision | Should -BeFalse
        [void][Craft.Services.OrchestratorBridge]::ActiveNames.Add($RunName)

        { Start-CIPPBaselineOrchestrator -Mode 'oneoff' -StandardName 'DisableGuests' -TriggeredBy 'tester' -Force } | Should -Throw -ExceptionType ([System.ArgumentException])

        Mock Get-CIPPBaselineWorkItems { New-WorkItem 'contoso.com' 'DisableGuests' }
        $null = Start-CIPPBaselineOrchestrator -Mode 'oneoff' -TenantFilter 'contoso.com' -StandardName 'DisableGuests' -TriggeredBy 'tester' -Force
        $script:Names[-1].OrchestratorName | Should -Not -Be $RunName
    }

    It 'refuses the same manual run while its prerequisites are still going, and keeps the name for the rest' {
        Mock Get-CIPPBaselineWorkItems { New-WorkItem 'contoso.com' 'DisableGuests'; New-WorkItem 'contoso.com' 'GroupTemplate#a' }
        $null = Start-CIPPBaselineOrchestrator -Mode 'oneoff' -TriggeredBy 'tester' -Force
        $RunName = $script:Names[0].PostExecution.Parameters.Next.RunName
        $script:Names[0].OrchestratorName | Should -Be "${RunName}_Prerequisites"

        $null = Start-CIPPBaselineOrchestrator -Mode 'oneoff' -TriggeredBy 'tester' -Force -AfterPrerequisites -RunId 'run-1' -QueueId 'queue-1' -RunName $RunName
        $script:Names[1].OrchestratorName | Should -Be $RunName
        $script:Names[1].AllowCollision | Should -BeFalse

        [void][Craft.Services.OrchestratorBridge]::ActiveNames.Add("${RunName}_Prerequisites")
        { Start-CIPPBaselineOrchestrator -Mode 'oneoff' -TriggeredBy 'tester' -Force } | Should -Throw -ExceptionType ([System.ArgumentException])
    }

    It 'keeps scheduled and verification runs on the shared run name' {
        function Get-CIPPFeatureFlag { param($Id) [pscustomobject]@{ Enabled = $true } }
        foreach ($Trigger in 'schedule', 'verification') {
            $null = Start-CIPPBaselineOrchestrator -Mode 'compare' -TriggeredBy $Trigger -StandardName 'DisableGuests'
        }
        $script:Names.Count | Should -Be 2
        @($script:Names.OrchestratorName | Select-Object -Unique) | Should -Be @('BaselineRun_compare')
    }
}

Describe 'Start-CIPPBaselineOrchestrator expired tenant overrides' {
    BeforeAll {
        function Get-CippTable { param($tablename) @{ TableName = $tablename } }
        function Get-CIPPAzDataTableEntity { param($TableName, $Filter) }
        function Remove-CIPPAzDataTableEntity { param($TableName, $Entity, [switch]$Force) }
        function Get-CIPPTenantLookup { @{ 'tid-1' = [pscustomobject]@{ defaultDomainName = 'contoso.com' } } }
        function Add-CIPPBaselineHistoryEvent { param($TenantFilter, $Standard, $Mode, $TriggeredBy, $Outcome, $Detail) }
    }

    BeforeEach {
        Mock Start-CIPPOrchestrator { }
        Mock Get-CIPPBaselineWorkItems { New-WorkItem 'contoso.com' 'DisableGuests' }
        Mock Remove-CIPPAzDataTableEntity { }
        Mock Add-CIPPBaselineHistoryEvent { }
        Mock Get-CIPPAzDataTableEntity {
            [pscustomobject]@{ RowKey = 'expired'; scopeId = 'tid-1'; standardName = 'DisableGuests'; expires = '1000'; reason = 'Pilot'; updatedBy = 'admin@contoso.com' }
            [pscustomobject]@{ RowKey = 'future'; scopeId = 'tid-1'; standardName = 'EnableMailTips'; expires = '9999999999'; reason = 'Later' }
            [pscustomobject]@{ RowKey = 'forever'; scopeId = 'tid-1'; standardName = 'DisableBasicAuth'; expires = ''; reason = 'Always' }
        }
    }

    It 'removes only the expired override and records why' {
        Start-CIPPBaselineOrchestrator -TenantFilter 'contoso.com' -Mode 'run' -TriggeredBy 'tester' -Force | Should -Be 1

        Should -Invoke Remove-CIPPAzDataTableEntity -Times 1 -Exactly -ParameterFilter { @($Entity).Count -eq 1 -and $Entity[0].RowKey -eq 'expired' }
        Should -Invoke Add-CIPPBaselineHistoryEvent -Times 1 -Exactly -ParameterFilter {
            $TenantFilter -eq 'contoso.com' -and $Standard -eq 'DisableGuests' -and $Outcome -eq 'Override Expired' -and $Detail -match 'Pilot'
        }
    }
}
