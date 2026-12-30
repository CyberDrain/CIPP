function Invoke-ExecListBackup {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        CIPP.Backup.Read
    .DESCRIPTION
        Lists stored CIPP backups, optionally narrowed by Type, tenantFilter or BackupName. NameOnly=true returns just the backup names and the items each one contains, without the backup payload. One backup named by BackupName that is stored gzipped (one JSON object per line) is returned as that file, Content-Type application/gzip.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)
    $Type = $Request.Query.Type ? [string]$Request.Query.Type : 'CIPP'
    if ($Type -notin @('CIPP', 'Scheduled')) {
        return ([HttpResponseContext]@{
                StatusCode = [HttpStatusCode]::BadRequest
                Body       = @{ Results = 'Type must be CIPP or Scheduled.' }
            })
    }

    if ($Type -eq 'CIPP') {
        # A CIPP backup holds the whole configuration, so reading one needs the same access as restoring one.
        $CanManage = $false
        try {
            $RestoreRequest = [pscustomobject]@{ Params = @{ CIPPEndpoint = 'ExecRestoreBackup' }; Headers = $Request.Headers; Query = [pscustomobject]@{}; Body = [pscustomobject]@{} }
            $CanManage = [bool](Test-CIPPAccess -Request $RestoreRequest) -and @(Test-CIPPAccess -Request $Request -TenantList) -contains 'AllTenants'
        } catch {
            $CanManage = $false
        }
        if (-not $CanManage) {
            return ([HttpResponseContext]@{
                    StatusCode = [HttpStatusCode]::Forbidden
                    Body       = @{ Results = 'CIPP backups can only be read by a user who can restore them.' }
                })
        }
    }

    $TenantFilter = $Request.Query.tenantFilter ?? $Request.Body.tenantFilter
    $NameOnly = $Request.Query.NameOnly -eq $true
    $BackupName = $Request.Query.BackupName

    $CippBackupParams = @{}
    $CippBackupParams.Type = $Type
    if ($TenantFilter) { $CippBackupParams.TenantFilter = $TenantFilter }
    if ($BackupName) { $CippBackupParams.Name = $BackupName }
    if ($NameOnly) { $CippBackupParams.NameOnly = $NameOnly }

    $Result = Get-CIPPBackup @CippBackupParams

    if ($Type -eq 'Scheduled') {
        # Keep only the tenants the caller may see. Older backups name their tenant only in the '<domain>_<date>' key.
        $TenantLookup = Get-CIPPTenantLookup
        $Result = $Result | ForEach-Object { [pscustomobject]@{ Tenant = $TenantLookup["$($_.customerId ? $_.customerId : ($_.RowKey -split '_')[0])"].customerId; Row = $_ } } |
            Select-CippAllowedTenantData -TenantProperty 'Tenant' | ForEach-Object { $_.Row }
    }

    $Named = @($Result)[0]
    if ($BackupName -and -not $NameOnly -and @($Result).Count -eq 1 -and $Named.BlobResourcePath -like '*.gz') {
        try {
            $Blob = New-CIPPAzStorageRequest -Service 'blob' -Resource $Named.BlobResourcePath -ErrorAction Stop
        } catch {
            return ([HttpResponseContext]@{
                    StatusCode = [HttpStatusCode]::InternalServerError
                    Body       = @{ Results = "The backup file could not be read: $($_.Exception.Message)" }
                })
        }
        return ([HttpResponseContext]@{
                StatusCode  = [HttpStatusCode]::OK
                ContentType = 'application/gzip'
                Headers     = @{ 'Content-Disposition' = "attachment; filename=`"$($Named.RowKey).ndjson.gz`"" }
                Body        = $Blob.Bytes
            })
    }

    if ($NameOnly) {
        try {
            $Processed = foreach ($item in $Result) {
                if ($Type -eq 'Scheduled') {
                    # A gzipped backup records its items and their entry counts in BackupItems.
                    $ItemCounts = if ($item.BackupItems) { $item.BackupItems | ConvertFrom-Json -AsHashtable }
                    $Items = if ($ItemCounts) {
                        @(foreach ($Name in $ItemCounts.Keys) { if ($ItemCounts[$Name]) { $Name } })
                    } else {
                        ($item.PSObject.Properties | Where-Object { $_.Name -notin @('TenantFilter', 'ETag', 'PartitionKey', 'RowKey', 'Timestamp', 'OriginalEntityId', 'SplitOverProps', 'PartIndex', 'Backup', 'BackupIsBlob', 'BackupItems', 'customerId') -and $_.Value }).Name
                    }
                    $Domain = ($item.RowKey -split '_')[0]
                    [PSCustomObject]@{
                        TenantFilter = $TenantLookup["$($item.customerId ? $item.customerId : $Domain)"].defaultDomainName ?? $Domain
                        BackupName   = $item.RowKey
                        Timestamp    = $item.Timestamp
                        Items        = $Items
                        ItemCounts   = $ItemCounts
                    }
                } else {
                    # Prefer stored indicator (BackupIsBlob) to avoid reading Backup field
                    $isBlob = $false
                    if ($null -ne $item.PSObject.Properties['BackupIsBlob']) {
                        try { $isBlob = [bool]$item.BackupIsBlob } catch { $isBlob = $false }
                    } else {
                        # Fallback heuristic for legacy rows if property missing
                        if ($null -ne $item.PSObject.Properties['Backup']) {
                            $b = $item.Backup
                            if ($b -is [string] -and ($b -like 'https://*' -or $b -like 'http://*')) { $isBlob = $true }
                        }
                    }
                    [PSCustomObject]@{
                        BackupName = $item.RowKey
                        Timestamp  = $item.Timestamp
                        Source     = if ($isBlob) { 'blob' } else { 'table' }
                    }
                }
            }
            $Result = if ($Processed) { @($Processed | Sort-Object Timestamp -Descending) } else { @() }
        } catch {
            Write-Warning "Error processing backup entries: $_"
            Write-Information $_.InvocationInfo.PositionMessage
        }
    }
    return ([HttpResponseContext]@{
            StatusCode = [HttpStatusCode]::OK
            Body       = @($Result)
        })
}
