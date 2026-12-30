function Push-ExecRunBackup {
    <#
    .FUNCTIONALITY
        Entrypoint
    .DESCRIPTION
        Queue worker behind Invoke-ExecRunBackup: creates a CIPP backup in the background.
    #>
    param($Item)

    $Result = New-CIPPBackup -backupType 'CIPP' -Headers $Item.Headers -APIName 'ExecRunBackup'
    # New-CIPPBackup logs its own failure
    if ($Result.BackupName) {
        Write-LogMessage -headers $Item.Headers -API 'ExecRunBackup' -message "Created CIPP backup $($Result.BackupName)" -Sev 'Info'
    }
}
