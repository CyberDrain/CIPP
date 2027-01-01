# The ScheduledTaskParts cleanup deletes rows, so every task row shape is pinned here, broken and healthy, together with the
# AzBobbyTables behaviour it relies on: how the splitter names part rows and that reassembly takes the root row's value.
# Scheduler state writes update only a split task's root row; a TaskState left on a part row keeps matching the pickup filter.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    function Get-CIPPTable { param($tablename) @{ Context = $tablename } }
    function Get-AzDataTableEntity { param($Context, $Filter, $Property) }
    function Remove-AzDataTableEntity { param($Context, $Entity, [switch]$Force) }
    function Update-AzDataTableEntity { param($Context, $Entity, $OperationType, [switch]$Force) }
    function Add-AzDataTableEntity { param($Context, $Entity, $OperationType, [switch]$Force) }
    function Write-LogMessage { param($API, $tenant, $message, $sev, $LogData) }
    function Get-CippException { param($Exception) $Exception }
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/ConvertTo-CIPPODataFilterValue.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPActivityTriggers/Public/Entrypoints/Activity Triggers/Maintenance/Push-TableCleanupTask.ps1')

    function New-Row {
        param($RowKey, $Root, $State, $PartitionKey = 'ScheduledTask')
        [pscustomobject]@{ PartitionKey = $PartitionKey; RowKey = $RowKey; ETag = "W/`"etag-$RowKey`""; OriginalEntityId = $Root; TaskState = $State }
    }

    # Runs the cleanup over a listing. Point reads of a root return a row only for the keys in -Existing.
    function Invoke-Cleanup {
        param([object[]]$Rows, [string[]]$Existing = @(), [switch]$PointReadFails)
        $script:Listing = $Rows
        $script:Existing = $Existing
        $script:PointReadFails = $PointReadFails.IsPresent
        $script:Removed = [System.Collections.Generic.List[object]]::new()
        $script:Updated = [System.Collections.Generic.List[object]]::new()
        $script:PointReads = [System.Collections.Generic.List[string]]::new()
        Push-TableCleanupTask -Item @{ Type = 'ScheduledTaskParts' }
    }

    $Core = @(foreach ($LoadContext in [System.Runtime.Loader.AssemblyLoadContext]::All) {
            foreach ($Assembly in $LoadContext.Assemblies) { if ($Assembly.GetName().Name -eq 'AzBobbyTables.Core') { $Assembly } }
        })[0]
    if (-not $Core) {
        Import-Module (Join-Path $RepoRoot 'Modules/AzBobbyTables') -ErrorAction Stop
        Get-AzDataTableSupportedEntityType | Out-Null
        $Core = @(foreach ($LoadContext in [System.Runtime.Loader.AssemblyLoadContext]::All) {
                foreach ($Assembly in $LoadContext.Assemblies) { if ($Assembly.GetName().Name -eq 'AzBobbyTables.Core') { $Assembly } }
            })[0]
    }
    $CoreContext = [System.Runtime.Loader.AssemblyLoadContext]::GetLoadContext($Core)
    $script:EntityType = $CoreContext.LoadFromAssemblyName([System.Reflection.AssemblyName]::new('Azure.Data.Tables')).GetType('Azure.Data.Tables.TableEntity')
    $script:Splitter = $Core.GetType('PipeHow.AzBobbyTables.Core.EntitySplitter')

    function New-TableEntity {
        param([System.Collections.Specialized.OrderedDictionary]$Properties)
        $Entity = [Activator]::CreateInstance($script:EntityType, @($Properties.PartitionKey, $Properties.RowKey))
        foreach ($Key in $Properties.Keys) { if ($Key -notin 'PartitionKey', 'RowKey') { $Entity[$Key] = $Properties[$Key] } }
        # A TableEntity is a dictionary: returned bare, the pipeline enumerates its pairs.
        , $Entity
    }

    function Split-Task {
        param([System.Collections.Specialized.OrderedDictionary]$Properties)
        $Rows = [System.Collections.Generic.List[object]]::new()
        $Arguments = [object[]]::new(1)
        $Arguments[0] = New-TableEntity $Properties
        foreach ($Row in $script:Splitter.GetMethod('Split').Invoke($null, $Arguments).Rows) { $Rows.Add($Row) }
        , $Rows
    }

    function Merge-Rows {
        param($Rows)
        $Entities = [Array]::CreateInstance($script:EntityType, $Rows.Count)
        for ($i = 0; $i -lt $Rows.Count; $i++) { $Entities[$i] = $Rows[$i] }
        $Merged = [System.Collections.Generic.List[object]]::new()
        foreach ($Entity in $script:Splitter.GetMethod('Reassemble').Invoke($null, @($Entities, $null, $null))) { $Merged.Add($Entity) }
        , $Merged
    }

    # What the cleanup's projected listing returns for physical rows.
    function ConvertTo-ListedRow {
        param($Row)
        $State = $null
        if ($Row.ContainsKey('TaskState')) { $State = $Row['TaskState'] }
        $Root = $null
        if ($Row.ContainsKey('OriginalEntityId')) { $Root = $Row['OriginalEntityId'] }
        New-Row -RowKey $Row.RowKey -Root $Root -State $State -PartitionKey $Row.PartitionKey
    }
}

Describe 'Push-TableCleanupTask ScheduledTaskParts' {
    BeforeEach {
        Mock Get-AzDataTableEntity {
            if ($Filter -like '*RowKey eq*') {
                $script:PointReads.Add($Filter)
                if ($script:PointReadFails) { throw 'point read failed' }
                foreach ($Key in $script:Existing) {
                    if ($Filter -ceq "PartitionKey eq 'ScheduledTask' and RowKey eq '$($Key.Replace("'", "''"))'") { [pscustomobject]@{ PartitionKey = 'ScheduledTask'; RowKey = $Key } }
                }
                return
            }
            $script:Listing
        }
        Mock Remove-AzDataTableEntity { foreach ($E in $Entity) { $script:Removed.Add($E) } }
        Mock Update-AzDataTableEntity { foreach ($E in $Entity) { $script:Updated.Add($E) } }
        Mock Add-AzDataTableEntity {}
        Mock Write-LogMessage {}
    }

    Context 'reads' {
        It 'lists the ScheduledTask partition once, keys, ETag, OriginalEntityId and TaskState only' {
            Invoke-Cleanup @()
            Should -Invoke Get-AzDataTableEntity -Times 1 -Exactly -ParameterFilter {
                $Filter -ceq "PartitionKey eq 'ScheduledTask'" -and (($Property | Sort-Object) -join ',') -ceq 'ETag,OriginalEntityId,PartitionKey,RowKey,TaskState'
            }
        }

        It 'writes and logs nothing for an empty table' {
            Invoke-Cleanup @()
            Should -Invoke Remove-AzDataTableEntity -Times 0 -Exactly
            Should -Invoke Update-AzDataTableEntity -Times 0 -Exactly
            Should -Invoke Write-LogMessage -Times 0 -Exactly
        }
    }

    Context 'rows it must leave alone' {
        It 'leaves <Case> untouched' -ForEach @(
            @{ Case = 'a plain task'; Rows = @(, @('plain', $null, 'Planned')) }
            @{ Case = 'a plain task that has no state'; Rows = @(, @('plain', $null, $null)) }
            @{ Case = 'a split task with its state only on the root'; Rows = @(@('t', 't', 'Completed'), @('t-part1', 't', $null), @('t-part2', 't', $null)) }
            @{ Case = 'a split task with its state only on a part row'; Rows = @(@('t', 't', $null), @('t-part1', 't', 'Planned')) }
            @{ Case = 'a split task whose root state is empty'; Rows = @(@('t', 't', ''), @('t-part1', 't', 'Planned')) }
            @{ Case = 'a part row already cleared'; Rows = @(@('t', 't', 'Completed'), @('t-part1', 't', '')) }
            @{ Case = 'a lone root row'; Rows = @(, @('t', 't', 'Planned')) }
            @{ Case = 'a row naming another task but not named as its part'; Rows = @(, @('other', 't', 'Planned')) }
            @{ Case = 'a part row without an index'; Rows = @(, @('t-part', 't', 'Planned')) }
            @{ Case = 'a part row with a non-numeric index'; Rows = @(, @('t-partX', 't', 'Planned')) }
            @{ Case = 'a part row with a suffix'; Rows = @(, @('t-part1-old', 't', 'Planned')) }
            @{ Case = 'a part row that differs from its root only in case'; Rows = @(, @('T-part1', 't', 'Planned')) }
            @{ Case = 'a part row whose root id has regex characters'; Rows = @(, @('aXb-part1', 'a.b', 'Planned')) }
            @{ Case = 'a part row with a prefix'; Rows = @(, @('xt-part1', 't', 'Planned')) }
            @{ Case = 'a row with an empty OriginalEntityId'; Rows = @(, @('t-part1', '', 'Planned')) }
        ) {
            Invoke-Cleanup @(foreach ($R in $Rows) { New-Row @R })
            $script:Removed.Count | Should -Be 0
            $script:Updated.Count | Should -Be 0
            $script:PointReads.Count | Should -Be 0
            Should -Invoke Write-LogMessage -Times 0 -Exactly
        }

        It 'ignores rows the listing returns without a RowKey' {
            Invoke-Cleanup @((New-Row -RowKey $null -Root 'gone' -State 'Planned'), (New-Row -RowKey '' -Root 'gone' -State 'Planned'))
            $script:Removed.Count | Should -Be 0
            $script:PointReads.Count | Should -Be 0
        }

        It 'ignores rows from another partition even when the listing returns them' {
            Invoke-Cleanup @(
                (New-Row -RowKey 'gone-part1' -Root 'gone' -State 'Planned' -PartitionKey 'Other')
                (New-Row -RowKey 't' -Root 't' -State 'Completed' -PartitionKey 'scheduledtask')
                (New-Row -RowKey 't-part1' -Root 't' -State 'Planned' -PartitionKey 'scheduledtask')
            )
            $script:Removed.Count | Should -Be 0
            $script:Updated.Count | Should -Be 0
        }
    }

    Context 'stale part rows' {
        It 'clears the state of a part row when the root has its own' {
            Invoke-Cleanup @((New-Row 'legacy' 'legacy' 'Completed'), (New-Row 'legacy-part1' 'legacy' 'Planned'))
            @($script:Updated.RowKey) | Should -Be @('legacy-part1')
            $script:Removed.Count | Should -Be 0
        }

        It 'clears every part row carrying a state, and only those' {
            Invoke-Cleanup @(
                (New-Row 't' 't' 'Completed')
                (New-Row 't-part1' 't' 'Planned')
                (New-Row 't-part2' 't' $null)
                (New-Row 't-part3' 't' 'Running')
                (New-Row 't-part10' 't' 'Failed - Planned')
            )
            @($script:Updated.RowKey | Sort-Object) | Should -Be @('t-part1', 't-part10', 't-part3')
        }

        It 'clears a part copy even when it matches the root state' {
            Invoke-Cleanup @((New-Row 't' 't' 'Planned'), (New-Row 't-part1' 't' 'Planned'))
            @($script:Updated.RowKey) | Should -Be @('t-part1')
        }

        It 'merges only the state, guarded by the listed ETag, and never forces' {
            Invoke-Cleanup @((New-Row 't' 't' 'Completed'), (New-Row 't-part1' 't' 'Planned'))
            Should -Invoke Update-AzDataTableEntity -Times 1 -Exactly -ParameterFilter { $OperationType -ceq 'UpdateMerge' -and -not $Force }
            Should -Invoke Add-AzDataTableEntity -Times 0 -Exactly
            $Entity = $script:Updated[0]
            ($Entity.Keys | Sort-Object) -join ',' | Should -Be 'ETag,PartitionKey,RowKey,TaskState'
            $Entity.TaskState | Should -Be ''
            $Entity.ETag | Should -Be 'W/"etag-t-part1"'
            $Entity.PartitionKey | Should -Be 'ScheduledTask'
        }

        It 'never updates a root row' {
            Invoke-Cleanup @((New-Row 'a' 'a' 'Completed'), (New-Row 'a-part1' 'a' 'Planned'), (New-Row 'b' 'b' 'Planned'), (New-Row 'b-part1' 'b' 'Completed'))
            @($script:Updated.RowKey | Sort-Object) | Should -Be @('a-part1', 'b-part1')
        }
    }

    Context 'orphaned part rows' {
        It 'deletes the part rows of a task whose root is gone, after confirming it with a point read' {
            Invoke-Cleanup @((New-Row 'gone-part1' 'gone' 'Planned'), (New-Row 'gone-part2' 'gone' $null), (New-Row 'gone-part3' 'gone' ''))
            @($script:PointReads) | Should -Be @("PartitionKey eq 'ScheduledTask' and RowKey eq 'gone'")
            @($script:Removed.RowKey | Sort-Object) | Should -Be @('gone-part1', 'gone-part2', 'gone-part3')
            Should -Invoke Remove-AzDataTableEntity -Times 1 -Exactly -ParameterFilter { $Force }
            Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Info' -and $message -like '*removed 3 orphaned*' }
        }

        It 'deletes by key only' {
            Invoke-Cleanup @(New-Row 'gone-part1' 'gone' 'Planned')
            ($script:Removed[0].Keys | Sort-Object) -join ',' | Should -Be 'PartitionKey,RowKey'
        }

        It 'keeps the parts when the point read finds the root the listing missed' {
            Invoke-Cleanup @((New-Row 'live-part1' 'live' 'Planned'), (New-Row 'live-part2' 'live' $null)) -Existing 'live'
            $script:PointReads.Count | Should -Be 1
            $script:Removed.Count | Should -Be 0
        }

        It 'deletes only the groups whose root is confirmed gone' {
            Invoke-Cleanup @((New-Row 'live-part1' 'live' 'Planned'), (New-Row 'gone-part1' 'gone' 'Planned')) -Existing 'live'
            $script:PointReads.Count | Should -Be 2
            @($script:Removed.RowKey) | Should -Be @('gone-part1')
        }

        It 'reads each missing root once however many parts it had' {
            Invoke-Cleanup @(foreach ($i in 1..7) { New-Row "gone-part$i" 'gone' $null })
            $script:PointReads.Count | Should -Be 1
            $script:Removed.Count | Should -Be 7
        }

        It 'escapes a quote in the root key it reads' {
            Invoke-Cleanup @(New-Row "o'brien-part1" "o'brien" 'Planned') -Existing "o'brien"
            @($script:PointReads) | Should -Be @("PartitionKey eq 'ScheduledTask' and RowKey eq 'o''brien'")
            $script:Removed.Count | Should -Be 0
        }

        It 'writes nothing at all when a point read fails' {
            Invoke-Cleanup @((New-Row 'gone-part1' 'gone' 'Planned'), (New-Row 't' 't' 'Completed'), (New-Row 't-part1' 't' 'Planned')) -PointReadFails
            Should -Invoke Remove-AzDataTableEntity -Times 0 -Exactly
            Should -Invoke Update-AzDataTableEntity -Times 0 -Exactly
            Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Error' }
        }
    }

    Context 'failures' {
        It 'writes nothing and logs an error when the listing fails' {
            Mock Get-AzDataTableEntity { throw 'listing failed' }
            Invoke-Cleanup @()
            Should -Invoke Remove-AzDataTableEntity -Times 0 -Exactly
            Should -Invoke Update-AzDataTableEntity -Times 0 -Exactly
            Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Error' }
        }

        It 'logs an error instead of throwing when the update is refused' {
            Mock Update-AzDataTableEntity { throw 'The update condition specified in the request was not satisfied' }
            { Invoke-Cleanup @((New-Row 't' 't' 'Completed'), (New-Row 't-part1' 't' 'Planned')) } | Should -Not -Throw
            Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Error' }
        }
    }

    Context 'a table holding every shape at once' {
        It 'deletes exactly the confirmed orphans and clears exactly the stale part rows' {
            Invoke-Cleanup @(
                (New-Row 'plain' $null 'Planned')
                (New-Row 'legacy' 'legacy' 'Completed'); (New-Row 'legacy-part1' 'legacy' 'Planned'); (New-Row 'legacy-part2' 'legacy' $null)
                (New-Row 'fresh' 'fresh' $null); (New-Row 'fresh-part1' 'fresh' 'Planned')
                (New-Row 'healthy' 'healthy' 'Planned'); (New-Row 'healthy-part1' 'healthy' $null)
                (New-Row 'gone-part1' 'gone' 'Planned'); (New-Row 'gone-part2' 'gone' $null)
                (New-Row 'missed-part1' 'missed' 'Planned')
                (New-Row 'other' 'gone' 'Planned')
                (New-Row 'gone-part2-old' 'gone' 'Planned')
            ) -Existing 'missed'
            @($script:Removed.RowKey | Sort-Object) | Should -Be @('gone-part1', 'gone-part2')
            @($script:Updated.RowKey) | Should -Be @('legacy-part1')
        }

        It 'does nothing on a second pass over its own result' {
            Invoke-Cleanup @((New-Row 'legacy' 'legacy' 'Completed'), (New-Row 'legacy-part1' 'legacy' ''), (New-Row 'fresh' 'fresh' $null), (New-Row 'fresh-part1' 'fresh' 'Planned'))
            $script:Removed.Count | Should -Be 0
            $script:Updated.Count | Should -Be 0
        }
    }
}

Describe 'ScheduledTaskParts against the vendored AzBobbyTables' {
    BeforeEach {
        Mock Get-AzDataTableEntity { if ($Filter -like '*RowKey eq*') { return }; $script:Listing }
        Mock Remove-AzDataTableEntity { foreach ($E in $Entity) { $script:Removed.Add($E) } }
        Mock Update-AzDataTableEntity { foreach ($E in $Entity) { $script:Updated.Add($E) } }
        Mock Write-LogMessage {}
        $script:Task = [ordered]@{
            PartitionKey = 'ScheduledTask'
            RowKey       = [guid]::NewGuid().ToString()
            Name         = 'Report'
            Parameters   = ('p' * 1500000)
            TaskState    = 'Planned'
        }
        $script:Rows = Split-Task $script:Task
    }

    It 'names split rows the way the cleanup expects: the root keeps its RowKey, parts are <root>-part<n>' {
        $script:Rows.Count | Should -BeGreaterThan 1
        $Root = $script:Task.RowKey
        $script:Rows[0].RowKey | Should -Be $Root
        $script:Rows[0]['OriginalEntityId'] | Should -Be $Root
        for ($i = 1; $i -lt $script:Rows.Count; $i++) {
            $script:Rows[$i].RowKey | Should -BeExactly "$Root-part$i"
            $script:Rows[$i]['OriginalEntityId'] | Should -Be $Root
        }
    }

    It 'leaves a freshly split task alone' {
        Invoke-Cleanup @(foreach ($Row in $script:Rows) { ConvertTo-ListedRow $Row })
        $script:Removed.Count | Should -Be 0
        $script:Updated.Count | Should -Be 0
    }

    It 'keeps TaskState on the root row, so a root-only update cannot leave a stale copy on a new task' {
        $script:Rows[0]['TaskState'] | Should -Be 'Planned'
        @($script:Rows.Where({ $_.ContainsKey('TaskState') })).Count | Should -Be 1
    }

    It 'clears the copy the old writer left on the last part row after a root-only update, and the task keeps every property' {
        # The old PowerShell writer put small properties on the last part row; the scheduler then updated only the root.
        $Last = $script:Rows[$script:Rows.Count - 1]
        $Last['TaskState'] = 'Planned'
        $script:Rows[0]['TaskState'] = 'Completed'

        Invoke-Cleanup @(foreach ($Row in $script:Rows) { ConvertTo-ListedRow $Row })
        @($script:Updated.RowKey) | Should -Be @($Last.RowKey)
        $script:Removed.Count | Should -Be 0

        $Last['TaskState'] = ''
        $Merged = Merge-Rows $script:Rows
        $Merged.Count | Should -Be 1
        $Merged[0]['TaskState'] | Should -Be 'Completed'
        $Merged[0]['Name'] | Should -Be 'Report'
        $Merged[0]['Parameters'] | Should -Be $script:Task.Parameters
    }

    It 'reassembles to the root state over a cleared part row whatever the root says' -ForEach @(
        @{ RootState = 'Planned' }, @{ RootState = 'Completed' }, @{ RootState = 'Running' }, @{ RootState = 'Failed - Planned' }
    ) {
        $Rows = [System.Collections.Generic.List[object]]::new()
        $Rows.Add((New-TableEntity ([ordered]@{ PartitionKey = 'ScheduledTask'; RowKey = 't'; OriginalEntityId = 't'; PartIndex = 0; PartCount = 2; TaskState = $RootState })))
        $Rows.Add((New-TableEntity ([ordered]@{ PartitionKey = 'ScheduledTask'; RowKey = 't-part1'; OriginalEntityId = 't'; PartIndex = 1; PartCount = 2; TaskState = '' })))
        $Merged = Merge-Rows $Rows
        $Merged[0]['TaskState'] | Should -Be $RootState
    }

    It 'treats every row of a split task whose root row is missing as an orphan' {
        Invoke-Cleanup @(foreach ($Row in $script:Rows) { if ($Row.RowKey -ne $script:Task.RowKey) { ConvertTo-ListedRow $Row } })
        @($script:Removed.RowKey | Sort-Object) | Should -Be @($script:Rows.RowKey | Where-Object { $_ -ne $script:Task.RowKey } | Sort-Object)
    }
}
