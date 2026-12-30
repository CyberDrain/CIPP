function Invoke-ExecRestoreBackup {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        CIPP.AppSettings.ReadWrite
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $APIName = $Request.Params.CIPPEndpoint

    # Types natively supported by Azure Table Storage — preserve these as-is
    $AzureTableTypes = @(
        [string], [int], [long], [double], [bool], [datetime], [guid], [byte[]]
    )
    # Only tables a CIPP backup contains (New-CIPPBackup) may be restored; keep the two lists in step.
    $RestorableTables = @(
        'AppPermissions', 'AccessRoleGroups', 'allowedAppRoles', 'ApiClients', 'CippReplacemap', 'CustomPowershellScripts',
        'CustomData', 'CustomDataMappings', 'CustomRoles', 'Config', 'CommunityRepos', 'Domains', 'GraphPresets',
        'GDAPRoles', 'GDAPRoleTemplates', 'ExcludedLicenses', 'templates', 'standards', 'SchedulerConfig', 'Extensions',
        'Extensionsconfig', 'CippMapping', 'WebhookRules', 'ScheduledTasks', 'DeltaQueries', 'TenantProperties',
        'TenantGroups', 'TenantGroupMembers', 'PartnerTenants', 'BaselineRollouts', 'Baselines', 'BaselineRolloutState',
        'BecReports', 'BecResults', 'NhiReports', 'NhiResults', 'Settings', 'trustedIps', 'FeatureFlags', 'SAMRoles',
        'CveExceptions', 'CyberInsuranceAttestations', 'ShadowAIConfig', 'AuditLogUserExclusions', 'LicensePricing',
        'CippReportTemplates', 'DiagnosticsPresets', 'AlertSnooze', 'UserSettings', 'tenantMode',
        'IntegratedAppPackages', 'BaselineAlignment', 'tenantDrift', 'GDAPInvites', 'OffboardingSnapshots', 'Tenants',
        'AccessIPRanges', 'allowedUsers'
    )
    $RestrictedTables = @('AccessRoleGroups', 'allowedAppRoles', 'AccessIPRanges', 'allowedUsers', 'ApiClients', 'CustomRoles', 'SAMRoles', 'tenantMode') # tables that require superadmin to restore
    $SkippedTables = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)

    # Request permissions follow role impersonation and API client roles.
    $AllowedPermissions = Get-CippRequestAllowedPermissions
    $IsSuperAdmin = $AllowedPermissions -contains 'CIPP.SuperAdmin.ReadWrite'

    # A CIPP backup is instance-wide, so a caller limited to some tenants cannot restore it.
    if (@(Test-CIPPAccess -Request $Request -TenantList) -notcontains 'AllTenants') {
        return ([HttpResponseContext]@{
                StatusCode = [HttpStatusCode]::Forbidden
                Body       = [pscustomobject]@{ 'Results' = 'Restoring a CIPP backup requires access to all tenants.' }
            })
    }

    $StatusCode = [HttpStatusCode]::OK
    $Restored = @{ Rows = 0 }
    try {
        $ByName = $Request.Body.BackupName -like 'CippBackup_*'
        $Backup = if ($ByName) { Get-CIPPBackup -Type 'CIPP' -Name $Request.Body.BackupName }
        if ($ByName -and -not $Backup) {
            $StatusCode = [HttpStatusCode]::NotFound
            $body = [pscustomobject]@{ 'Results' = 'Backup not found.' }
        } else {
            # Categories restored whole (table, or templates:<PartitionKey>)
            $SelectedTypes = @($Request.Body.SelectedTypes)
            # Single rows ('table|PartitionKey|RowKey') from categories that are only partly selected
            $SelectedItems = $Request.Body.SelectedItems
            $Select = $ByName -and ($Request.Body.SelectedTypes -or $null -ne $SelectedItems)
            $ItemSet = [System.Collections.Generic.HashSet[string]]::new([string[]]@($SelectedItems), [System.StringComparer]::Ordinal)
            # A row from an uploaded file cannot vouch that a DLP template capture is complete.
            $DropProperties = if ($ByName) { @('table', 'ETag', 'Timestamp') } else { @('table', 'ETag', 'Timestamp', 'CompleteSnapshotHash') }

            & {
                if (-not $ByName) {
                    # An uploaded file, posted in chunks of rows
                    $Request.Body
                } elseif ($Backup.BlobResourcePath -like '*.gz') {
                    Read-CIPPBackupBlob -Resource $Backup.BlobResourcePath
                } elseif ($Backup.Backup -is [string]) {
                    try {
                        $Backup.Backup | ConvertFrom-Json -ErrorAction Stop
                    } catch {
                        throw "Failed to parse backup JSON: $($_.Exception.Message)"
                    }
                } else {
                    $Backup.Backup
                }
            } | & {
                process {
                    if ($Select) {
                        $TypeKey = if ($_.table -eq 'templates') { "templates:$($_.PartitionKey)" } else { $_.table }
                        if ($SelectedTypes -notcontains $TypeKey -and -not $ItemSet.Contains("$($_.table)|$($_.PartitionKey)|$($_.RowKey)")) { return }
                    }
                    if ($_.table -like 'cache*') { return }
                    if ($_.table -eq 'Config' -and $_.PartitionKey -eq 'OffloadFunctions') { return }
                    if ($RestorableTables -notcontains $_.table -or ($RestrictedTables -contains $_.table -and -not $IsSuperAdmin)) {
                        $null = $SkippedTables.Add([string]$_.table)
                        return
                    }
                    $Entity = @{}
                    foreach ($Property in $_.PSObject.Properties) {
                        if ($Property.Name -in $DropProperties) { continue }
                        $Value = $Property.Value
                        $Entity[$Property.Name] = if ($null -ne $Value -and $AzureTableTypes -contains $Value.GetType()) { $Value } else { [string]$Value }
                    }
                    # [SOVRATIS OVERRIDE START]
                    # Backups hold envelopes for protected properties; the write below encrypts, so open them first.
                    # A row that cannot be decrypted is reported as skipped instead of being stored unusable.
                    $Entity = ConvertFrom-SovratisBackupEntity -Table $_.table -Entity $Entity
                    if ($null -eq $Entity) { $null = $SkippedTables.Add([string]$_.table); return }
                    # [SOVRATIS OVERRIDE END]
                    $Table = Get-CippTable -tablename $_.table
                    # Rows of an older backup may be the parts of a split entity; they are written as they are.
                    Add-CIPPAzDataTableEntity @Table -Entity $Entity -Force
                    $Restored.Rows++
                }
            }
            $Source = if ($ByName) { "backup $($Request.Body.BackupName)" } else { 'uploaded backup' }
            Write-LogMessage -headers $Request.Headers -API $APIName -message "Restored $Source - $($Restored.Rows) rows restored" -Sev 'Info'
            $body = [pscustomobject]@{
                'Results' = "Successfully restored $($Restored.Rows) rows from backup.$(if ($SkippedTables.Count -gt 0) { " Skipped rows for tables you cannot restore: $(@($SkippedTables) -join ', ')." })"
            }
        }
    } catch {
        Write-LogMessage -headers $Request.Headers -API $APIName -message "Failed to restore backup: $($_.Exception.Message)" -Sev 'Error' -LogData (Get-CippException -Exception $_)
        $StatusCode = [HttpStatusCode]::InternalServerError
        $body = [pscustomobject]@{'Results' = "Backup restore failed after $($Restored.Rows) rows: $($_.Exception.Message)" }
    }

    # A restore can replace role definitions and IP ranges
    if ($Restored.Rows) { Clear-CippAccessScopeCache }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = $body
        })

}
