function New-CIPPRestore {
    [CmdletBinding()]
    param (
        $TenantFilter,
        $Type = 'Scheduled',
        $RestoreValues,
        $APIName = 'CIPP Restore',
        $Headers
    )

    Write-Information "Scheduled Restore psproperties: $(([pscustomobject]$RestoreValues).psobject.Properties)"
    Write-LogMessage -headers $Headers -API $APINAME -message 'Restored backup' -Sev 'Debug'
    # Optional per-category item selection; a category without an entry restores everything in it.
    $ItemSelection = if ($RestoreValues.items) { [pscustomobject]$RestoreValues.items }
    $Categories = @(([pscustomobject]$RestoreValues).psobject.Properties | Where-Object { $_.Value -eq $true -and $_.Name -notin 'email', 'webhook', 'psa', 'backup', 'overwrite', 'items' } | Select-Object -ExpandProperty Name)

    # The backup is read once for every category.
    $Backup = Get-CIPPBackup -Type 'Scheduled' -Name $RestoreValues.backup
    $BackupData = if ($Backup.BlobResourcePath -like '*.gz') {
        # One line per entry; an item missing from BackupItems was not captured in full and is not restored.
        $Captured = if ($Backup.BackupItems) { $Backup.BackupItems | ConvertFrom-Json -AsHashtable } else { @{} }
        $Entries = @{}
        foreach ($Category in $Categories) {
            if ($Captured.ContainsKey($Category)) { $Entries[$Category] = [System.Collections.Generic.List[object]]::new() }
        }
        if ($Entries.Count -gt 0) {
            Read-CIPPBackupBlob -Resource $Backup.BlobResourcePath | & {
                process {
                    $List = $Entries[$_.item]
                    if ($null -ne $List) { $List.Add($_.data) }
                }
            }
        }
        $Data = [ordered]@{ TenantFilter = $Backup.TenantFilter }
        if ($Backup.customerId) { $Data.customerId = $Backup.customerId }
        # A single entry stands alone, as it did in a JSON backup.
        foreach ($Category in $Entries.Keys) { $Data[$Category] = if ($Entries[$Category].Count -eq 1) { $Entries[$Category][0] } else { $Entries[$Category].ToArray() } }
        [pscustomobject]$Data
    } elseif ($Backup.BackupIsBlobLink) {
        try {
            $Backup.Backup | ConvertFrom-Json
        } catch {
            Write-Warning "Failed to parse blob backup data: $($_.Exception.Message)"
            $Backup
        }
    } else {
        $Backup
    }

    $RestoreData = foreach ($ScheduledBackup in $Categories) {
        Write-Information "Restoring $ScheduledBackup for tenant $TenantFilter"
        $TaskParams = @{ Task = $ScheduledBackup; TenantFilter = $TenantFilter; backup = $RestoreValues.backup; BackupData = $BackupData; overwrite = $RestoreValues.overwrite; Headers = $Headers; APIName = $APIName }
        if ($ItemSelection -and $null -ne $ItemSelection.PSObject.Properties[$ScheduledBackup]) { $TaskParams.Items = @($ItemSelection.$ScheduledBackup) }
        New-CIPPRestoreTask @TaskParams
    }
    return $RestoreData
}
