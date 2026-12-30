function New-CIPPBackup {
    [CmdletBinding(SupportsShouldProcess = $true)]
    param (
        [Parameter(Mandatory = $true)]
        [ValidateSet('CIPP', 'Scheduled')]
        [string]$backupType,

        $StorageOutput = 'default',

        [Parameter(Mandatory = $false)]
        [string]$TenantFilter,

        $ScheduledBackupValues,
        $APIName = 'CIPP Backup',
        $Headers
    )

    # Always CIPP's own storage: a caller-chosen account would receive the whole configuration.
    $ConnectionString = $env:AzureWebJobsStorage

    # Validate that TenantFilter is provided for Scheduled backups
    if ($backupType -eq 'Scheduled' -and [string]::IsNullOrEmpty($TenantFilter)) {
        throw 'TenantFilter is required for Scheduled backups'
    }

    $BackupTables = @(
        'AppPermissions'
        'AccessRoleGroups'
        'AccessIPRanges'
        'allowedAppRoles'
        'allowedUsers'
        'ApiClients'
        'CippReplacemap'
        'CustomPowershellScripts'
        'CustomData'
        'CustomRoles'
        'Config'
        'CommunityRepos'
        'Domains'
        'GraphPresets'
        'GDAPRoles'
        'GDAPRoleTemplates'
        'ExcludedLicenses'
        'templates'
        'standards'
        'SchedulerConfig'
        'Extensions'
        'WebhookRules'
        'ScheduledTasks'
        'DeltaQueries'
        'TenantProperties'
        'TenantGroups'
        'TenantGroupMembers'
        'PartnerTenants'
        'BaselineRollouts'
        'Baselines'
        'BaselineRolloutState'
        'BecReports'
        'BecResults'
        'NhiReports'
        'NhiResults'
        'Settings'
        'trustedIps'
        'FeatureFlags'
        'SAMRoles'
        'CustomDataMappings'
        'CippMapping'
        'Extensionsconfig'
        'CveExceptions'
        'CyberInsuranceAttestations'
        'ShadowAIConfig'
        'AuditLogUserExclusions'
        'LicensePricing'
        'CippReportTemplates'
        'DiagnosticsPresets'
        'AlertSnooze'
        'UserSettings'
        'tenantMode'
        'IntegratedAppPackages'
        'BaselineAlignment'
        'tenantDrift'
        'GDAPInvites'
        'OffboardingSnapshots'
    )

    try {
        $Stamp = (Get-Date).ToString('yyyy-MM-dd-HHmm')
        if ($backupType -eq 'CIPP') {
            $RowKey = "CIPPBackup_$Stamp"
            $TableName = 'CIPPBackup'
            $ContainerName = 'cipp-backups'
        } else {
            # A schedule can hold the tenant's customerId
            $BackupTenant = @(Get-Tenants -TenantFilter $TenantFilter)
            if ($BackupTenant.Count -eq 1) { $TenantFilter = $BackupTenant[0].defaultDomainName }
            $RowKey = "$($TenantFilter)_$Stamp"
            $TableName = 'ScheduledBackup'
            $ContainerName = 'scheduled-backups'
        }
        # One blob of gzipped JSON lines: a CIPP backup line is a row with a 'table' property, a tenant backup
        # line is { item; data } per entry. The table row points at it; BackupItems lists a tenant backup's items.
        $BlobName = "$RowKey.ndjson.gz"
        $Resource = "$ContainerName/$BlobName"
        $Entity = @{
            PartitionKey = $TableName
            RowKey       = $RowKey
            BackupIsBlob = $true
        }

        $Containers = @(New-CIPPAzStorageRequest -Service 'blob' -Component 'list' -ConnectionString $ConnectionString -ErrorAction SilentlyContinue)
        if (-not $Containers.Where({ $_.Name -eq $ContainerName }, 'First')) {
            # A failed create shows up as the first block upload failing.
            $null = New-CIPPAzStorageRequest -Service 'blob' -Resource $ContainerName -Method 'PUT' -QueryParams @{ restype = 'container' } -ConnectionString $ConnectionString -ErrorAction SilentlyContinue
        }

        if ($backupType -eq 'CIPP') {
            $KeepResults = @('DomainAnalyser', 'table', 'Timestamp', 'ETag')
            $DropResults = @('DomainAnalyser', 'table', 'Timestamp', 'ETag', 'Results')
            # Excluded properties are removed in place and the table is added as the last property.
            $Emit = {
                process {
                    if ($BackupTable -eq 'Config' -and $_.PartitionKey -eq 'OffloadFunctions') { return }
                    # Rows prefixed with '_' are user sync bookkeeping, rebuilt on the next sync.
                    if ($BackupTable -eq 'allowedUsers' -and "$($_.RowKey)".StartsWith('_')) { return }
                    $Properties = $_.PSObject.Properties
                    foreach ($Name in $Exclude) { $Properties.Remove($Name) }
                    $Properties.Add([psnoteproperty]::new('table', $BackupTable))
                    $_
                }
            }
            & {
                foreach ($BackupTable in $BackupTables) {
                    $Table = Get-CippTable -tablename $BackupTable
                    if ($BackupTable -in 'BecResults', 'NhiResults') {
                        $Exclude = $KeepResults
                        # A result is often split over many large rows, and a streamed read holds every split row of
                        # the table until it ends: list the keys, then read one result at a time.
                        foreach ($Key in @(Get-CIPPAzDataTableEntity @Table -Property 'PartitionKey', 'RowKey')) {
                            if ($Key.RowKey -match '-part\d+$') { continue }
                            $Filter = "PartitionKey eq '{0}' and RowKey eq '{1}'" -f ($Key.PartitionKey -replace "'", "''"), ($Key.RowKey -replace "'", "''")
                            # Part rows are found by RowKey prefix, which can bring back other results sharing it.
                            Get-CIPPAzDataTableEntity @Table -Filter $Filter | & { process { if ($_.RowKey -ceq $Key.RowKey) { $_ } } } | & $Emit
                        }
                        continue
                    }
                    $Exclude = $DropResults
                    if ($BackupTable -eq 'ScheduledTasks') {
                        Get-CIPPAzDataTableEntity @Table -Filter "TaskState ne 'Completed'" -Stream | & $Emit
                    } else {
                        Get-CIPPAzDataTableEntity @Table -Stream | & $Emit
                    }
                }
                # GDAP tenants are rebuilt from the partner's relationships; exclusions and direct tenants
                # exist only in this table, so those rows are the ones kept.
                $TenantsTable = Get-CippTable -tablename 'Tenants'
                $TenantRows = Get-CIPPAzDataTableEntity @TenantsTable -Filter "PartitionKey eq 'Tenants' and (Excluded eq true or delegatedPrivilegeStatus eq 'directTenant')"
                foreach ($TenantRow in $TenantRows) {
                    $BackupRow = if ($TenantRow.delegatedPrivilegeStatus -eq 'directTenant') {
                        # Restored as needing a refresh: the token is not part of the backup.
                        $TenantRow | Select-Object PartitionKey, RowKey, customerId, defaultDomainName, initialDomainName, displayName, delegatedPrivilegeStatus, directTenantUserPrincipalName, @{l = 'directTenantAuthDate'; e = { if ($_.directTenantAuthDate -is [DateTimeOffset]) { $_.directTenantAuthDate.UtcDateTime.ToString('o') } else { $_.directTenantAuthDate } } }, Excluded, ExcludeDate, ExcludeUser, @{l = 'RequiresRefresh'; e = { $true } }
                    } else {
                        $TenantRow | Select-Object PartitionKey, RowKey, customerId, defaultDomainName, displayName, Excluded, ExcludeDate, ExcludeUser
                    }
                    $BackupRow.PSObject.Properties.Add([psnoteproperty]::new('table', 'Tenants'))
                    $BackupRow
                }
            } | Write-CIPPBackupBlob -Resource $Resource -ConnectionString $ConnectionString
        } else {
            if ($BackupTenant.Count -eq 1) { $Entity['customerId'] = $BackupTenant[0].customerId }
            $Entity['TenantFilter'] = $TenantFilter
            # Entries per item; an item whose capture failed is left out, as it was from a single JSON backup.
            $ItemCounts = [ordered]@{}
            & {
                # A schedule stores every component, the ones switched off as false.
                foreach ($Item in ([pscustomobject]$ScheduledBackupValues).PSObject.Properties.Where({ $_.Value -ne $false }).Name) {
                    $ItemCounts[$Item] = 0
                    try {
                        New-CIPPBackupTask -Task $Item -TenantFilter $TenantFilter | & {
                            process {
                                $ItemCounts[$Item]++
                                [pscustomobject]@{ item = $Item; data = $_ }
                            }
                        }
                    } catch {
                        if ($_.FullyQualifiedErrorId -like 'CIPPBackupUploadFailed*') { throw }
                        $ItemCounts.Remove($Item)
                        $CaptureError = "$Item failed: $($_.Exception.Message)"
                        Write-Information "Failed to create backup for $Item - $($_.Exception.Message)"
                    }
                }
                # Thrown before the blob is committed: a failed backup must not look like a tenant without entries.
                if ($CaptureError -and -not ($ItemCounts.Values -gt 0)) { throw "Nothing was backed up. $CaptureError" }
            } | Write-CIPPBackupBlob -Resource $Resource -ConnectionString $ConnectionString
            $Entity['BackupItems'] = [CIPP.CippJson]::ToJson($ItemCounts, 5)
        }

        # Full blob URL for the table row
        $csParts = @{}
        foreach ($p in ($ConnectionString -split ';')) {
            if (-not [string]::IsNullOrWhiteSpace($p)) {
                $kv = $p -split '=', 2
                if ($kv.Length -eq 2) { $csParts[$kv[0]] = $kv[1] }
            }
        }
        if ($csParts['UseDevelopmentStorage'] -eq 'true') {
            $base = 'http://127.0.0.1:10000/devstoreaccount1'
        } elseif ($csParts['BlobEndpoint']) {
            $base = ($csParts['BlobEndpoint']).TrimEnd('/')
        } else {
            $base = '{0}://{1}.blob.{2}' -f ($csParts['DefaultEndpointsProtocol'] ?? 'https'), $csParts['AccountName'], ($csParts['EndpointSuffix'] ?? 'core.windows.net')
        }
        $Entity['Backup'] = "$base/$Resource"

        # Best-effort off-site replication to an external storage account.
        $ReplType = if ($backupType -eq 'CIPP') { 'Core' } else { 'Tenant' }
        Push-CIPPBackupReplication -BackupType $ReplType -BlobName $BlobName -Resource $Resource -Headers $Headers

        $Table = Get-CippTable -tablename $TableName
        if ($PSCmdlet.ShouldProcess("$backupType Backup", 'Create')) {
            Add-CIPPAzDataTableEntity @Table -Entity $Entity -Force
            Write-LogMessage -headers $Headers -API $APIName -message "Created $backupType backup $RowKey" -Sev 'Debug'
        }
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        Write-LogMessage -headers $Headers -API $APIName -message "Failed to create backup: $($ErrorMessage.NormalizedError)" -Sev 'Error' -LogData $ErrorMessage
        return [pscustomobject]@{'Results' = "Backup Creation failed: $($ErrorMessage.NormalizedError)" }
    }

    return [pscustomobject]@{
        BackupName  = $RowKey
        BackupState = 'Backup finished successfully'
    }
}
