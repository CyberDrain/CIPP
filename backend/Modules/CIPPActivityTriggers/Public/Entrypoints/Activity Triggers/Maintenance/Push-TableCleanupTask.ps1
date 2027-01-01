function Push-TableCleanupTask {
    [CmdletBinding(SupportsShouldProcess = $true)]
    param (
        [Parameter(Mandatory = $true)]
        $Item
    )

    $Type = $Item.Type
    Write-Information "#### Starting $($Type) task..."
    if ($PSCmdlet.ShouldProcess('Start-TableCleanup', 'Starting Table Cleanup')) {
        if ($Type -eq 'DeleteTable') {
            $DeleteTables = $Item.Tables
            foreach ($Table in $DeleteTables) {
                try {
                    $Table = Get-CIPPTable -tablename $Table
                    if ($Table) {
                        Write-Information "Deleting table $($Table.Context.TableName)"
                        try {
                            Remove-AzDataTable -Context $Table.Context
                            # Drop it from the Get-CIPPTable cache so it gets recreated on next use.
                            Unregister-CIPPTable -TableName $Table.Context.TableName
                        } catch {
                            #Write-LogMessage -API 'TableCleanup' -message "Failed to delete table $($Table.Context.TableName)" -sev Error -LogData (Get-CippException -Exception $_)
                        }
                    }
                } catch {
                    Write-Information "Table $Table not found"
                }
            }
            Write-Information "#### $($Type) task complete for $($Item.TableName)"
        } elseif ($Type -eq 'CleanupRule') {
            if ($Item.Where) {
                $Where = [scriptblock]::Create($Item.Where)
            } else {
                $Where = { $true }
            }

            $DataTableProps = $Item.DataTableProps | ConvertTo-Json | ConvertFrom-Json -AsHashtable
            $Table = Get-CIPPTable -tablename $Item.TableName
            $CleanupCompleted = $false

            $RowsRemoved = 0
            do {
                Write-Information "Fetching entities from $($Item.TableName) with filter: $($DataTableProps.Filter)"
                try {
                    $Entities = Get-AzDataTableEntity @Table @DataTableProps | Where-Object $Where
                    if ($Entities) {
                        Write-Information "Removing $($Entities.Count) entities from $($Item.TableName)"
                        try {
                            if ($Item.RawDelete) {
                                Remove-AzDataTableEntity @Table -Entity $Entities -Force
                            } else {
                                Remove-CIPPAzDataTableEntity @Table -Entity $Entities -Force
                            }
                            $RowsRemoved += $Entities.Count
                            if ($DataTableProps.First -and $Entities.Count -lt $DataTableProps.First) {
                                $CleanupCompleted = $true
                            }
                        } catch {
                            Write-LogMessage -API 'TableCleanup' -message "Failed to remove entities from $($Item.TableName)" -sev Error -LogData (Get-CippException -Exception $_)
                            $CleanupCompleted = $true
                        }
                    } else {
                        Write-Information "No entities found for cleanup in $($Item.TableName)"
                        $CleanupCompleted = $true
                    }
                } catch {
                    Write-Warning "Failed to fetch entities from $($Item.TableName): $($_.Exception.Message)"
                    $CleanupCompleted = $true
                }
            } while (!$CleanupCompleted)
            Write-Information "#### $($Type) task complete for $($Item.TableName). Rows removed: $RowsRemoved"
        } elseif ($Type -eq 'ScheduledTaskParts') {
            # Scheduler state writes update only a split task's root row. A TaskState left on a part row keeps matching the
            # scheduler's pickup filter, so every poll reassembles the whole task. Reassembly already takes the root's value.
            try {
                $Table = Get-CIPPTable -tablename 'ScheduledTasks'
                $Rows = Get-AzDataTableEntity @Table -Filter "PartitionKey eq 'ScheduledTask'" -Property @('PartitionKey', 'RowKey', 'ETag', 'OriginalEntityId', 'TaskState')
                $ByRowKey = @{}
                foreach ($Row in $Rows) {
                    if ($Row.PartitionKey -ceq 'ScheduledTask' -and $Row.RowKey) { $ByRowKey[[string]$Row.RowKey] = $Row }
                }
                $OrphansByRoot = @{}
                $Stale = [System.Collections.Generic.List[object]]::new()
                foreach ($Row in $ByRowKey.Values) {
                    $RootKey = [string]$Row.OriginalEntityId
                    # Only rows named the way the splitter names parts; a root row carries its own RowKey as OriginalEntityId.
                    if (-not $RootKey -or $Row.RowKey -cnotmatch "^$([regex]::Escape($RootKey))-part\d+$") { continue }
                    $Root = $ByRowKey[$RootKey]
                    if ($null -eq $Root) {
                        if (-not $OrphansByRoot.ContainsKey($RootKey)) { $OrphansByRoot[$RootKey] = [System.Collections.Generic.List[object]]::new() }
                        $OrphansByRoot[$RootKey].Add(@{ PartitionKey = $Row.PartitionKey; RowKey = $Row.RowKey })
                    } elseif ($Root.TaskState -and $Row.TaskState) {
                        $Stale.Add(@{ PartitionKey = $Row.PartitionKey; RowKey = $Row.RowKey; ETag = $Row.ETag; TaskState = '' })
                    }
                }
                # A listing that missed a root must not cost a live task its parts, so each root is confirmed gone by its own read.
                $Orphans = [System.Collections.Generic.List[object]]::new()
                foreach ($RootKey in $OrphansByRoot.Keys) {
                    $Found = Get-AzDataTableEntity @Table -Filter "PartitionKey eq 'ScheduledTask' and RowKey eq '$(ConvertTo-CIPPODataFilterValue -Value $RootKey)'" -Property @('PartitionKey', 'RowKey')
                    if (-not $Found) { $Orphans.AddRange($OrphansByRoot[$RootKey]) }
                }
                if ($Orphans.Count -gt 0) { Remove-AzDataTableEntity @Table -Entity $Orphans.ToArray() -Force }
                # UpdateMerge with the listed ETag fails on a row that changed or no longer exists, instead of writing it.
                if ($Stale.Count -gt 0) { Update-AzDataTableEntity @Table -Entity $Stale.ToArray() -OperationType UpdateMerge }
                if ($Orphans.Count -gt 0 -or $Stale.Count -gt 0) {
                    Write-LogMessage -API 'TableCleanup' -tenant 'Global' -message "Scheduled tasks: removed $($Orphans.Count) orphaned part rows and cleared a stale state on $($Stale.Count)" -sev Info
                }
            } catch {
                Write-LogMessage -API 'TableCleanup' -tenant 'Global' -message 'Failed to clean up scheduled task part rows' -sev Error -LogData (Get-CippException -Exception $_)
            }
        } else {
            Write-Warning "Unknown task type: $Type"
        }
    }

}
