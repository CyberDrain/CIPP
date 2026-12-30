function Push-CippExtensionData {
    param(
        $TenantFilter,
        $Extension,
        # A batch item from the Hudu daily fan-out (Invoke-HuduExtensionScheduler)
        $Item
    )
    if ($Item) {
        $TenantFilter = $Item.TenantFilter
        $Extension = $Item.Extension
    }

    $Table = Get-CIPPTable -TableName Extensionsconfig
    $Config = (Get-CIPPAzDataTableEntity @Table).config | ConvertFrom-Json -ea stop

    switch ($Extension) {
        'Hudu' {
            if ($Config.Hudu.Enabled) {
                Write-Information 'Perfoming Hudu Extension Sync...'
                $Result = Invoke-HuduExtensionSync -TenantFilter $TenantFilter
                # No scheduled task keeps the result any more, so its errors go to the logbook
                if ($Result.Errors.Count) {
                    Write-LogMessage -tenant $TenantFilter -API 'Hudu Sync' -message "Hudu sync finished with $($Result.Errors.Count) errors" -LogData @($Result.Errors) -sev 'Warning'
                }
                $Result
            }
        }
        'CustomData' {
            Write-Information 'Perfoming Custom Data Extension Sync...'
            Invoke-CustomDataSync -TenantFilter $TenantFilter
        }
    }
}
