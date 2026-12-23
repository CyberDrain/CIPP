# A tracker polls the runs it just started; one Craft has not started yet must not read as finished.

BeforeAll {
    $BackendRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    ([PSObject].Assembly.GetType('System.Management.Automation.TypeAccelerators')).GetMethod('Add').Invoke(
        $null, @('HttpStatusCode', [System.Net.HttpStatusCode]))
    class HttpResponseContext { [int]$StatusCode; [object]$Body }

    function Get-CippTable { param($TableName) @{} }
    function Get-CIPPAzDataTableEntity { param($Filter) }
    function Get-CIPPQueueData { param($QueueId) }
    function Select-CippAllowedQueueData { param($Queues, $User) $Queues }
    . (Join-Path $BackendRoot 'Modules/CIPPCore/Public/ConvertTo-CIPPODataFilterValue.ps1')
    . (Join-Path $BackendRoot 'Modules/CIPPHTTP/Public/Entrypoints/HTTP Functions/CIPP/Core/Invoke-ListCippQueues.ps1')

    function Invoke-List { Invoke-ListCippQueues -Request ([pscustomobject]@{ Query = @{ QueueIds = 'started,pending' }; Headers = @{} }) }
}

Describe 'Invoke-ListCippQueues' {
    BeforeEach {
        $script:PreviousCippNg = $env:CIPPNG
        $env:CIPPNG = 'true'
        Mock Get-CIPPQueueData { if ($QueueId -eq 'started') { [pscustomobject]@{ Name = 'Run 1'; Status = 'Completed'; TotalTasks = 3; CompletedTasks = 3 } } }
    }
    AfterEach { $env:CIPPNG = $script:PreviousCippNg }

    It 'reports a run registered moments ago as queued, so the set keeps running' {
        Mock Get-CIPPAzDataTableEntity { [pscustomobject]@{ RowKey = 'pending'; Name = 'Run 2'; TotalTasks = 4; Timestamp = [DateTimeOffset]::UtcNow.AddSeconds(-5) } }
        $Body = (Invoke-List).Body
        $Body.Summary.Status | Should -Be 'Running'
        $Body.Summary.TotalTasks | Should -Be 7
        @($Body.MissingQueueIds).Count | Should -Be 0
        @($Body.Queues).Where({ $_.QueueId -eq 'pending' })[0].Status | Should -Be 'Queued'
    }

    It 'still treats a run whose entry is old, or gone, as finished' -ForEach @(
        @{ Case = 'old'; Entry = { [pscustomobject]@{ RowKey = 'pending'; Name = 'Run 2'; TotalTasks = 4; Timestamp = [DateTimeOffset]::UtcNow.AddHours(-2) } } }
        @{ Case = 'gone'; Entry = { } }
    ) {
        Mock Get-CIPPAzDataTableEntity $Entry
        $Body = (Invoke-List).Body
        $Body.Summary.Status | Should -Be 'Completed'
        @($Body.MissingQueueIds) | Should -Be @('pending')
    }
}
