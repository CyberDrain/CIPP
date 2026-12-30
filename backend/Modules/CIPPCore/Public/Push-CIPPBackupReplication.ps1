function Push-CIPPBackupReplication {
    <#
    .SYNOPSIS
        Replicates a CIPP backup blob to an external storage account using a container SAS URL.

    .DESCRIPTION
        After a backup blob is written to the CIPP-bound storage account, this helper copies it to an
        external Azure Storage container in 4 MiB ranges, as blocks committed once every range is copied. The destination is described by a
        container-level SAS URL (with write+create permission) stored in Key Vault, so the secret
        never lands in table storage or the browser.

        There are two independent replication targets:
          Core   -> KV secret 'BackupReplicationCore'   (Config RowKey 'Core')   for CIPP backups
          Tenant -> KV secret 'BackupReplicationTenant'  (Config RowKey 'Tenant') for scheduled tenant backups

        Replication is best-effort: any failure is logged but never thrown, so a replication problem
        can never abort the underlying backup.

    .PARAMETER BackupType
        'Core' for CIPP backups, 'Tenant' for scheduled tenant backups.

    .PARAMETER BlobName
        The blob file name to write (e.g. 'CIPPBackup_2024-01-15-1430.ndjson.gz').

    .PARAMETER Resource
        The backup blob to copy, as container/blob in CIPP's storage account.

    .PARAMETER Headers
        Request headers passed through to Write-LogMessage for attribution.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [ValidateSet('Core', 'Tenant')]
        [string]$BackupType,

        [Parameter(Mandatory = $true)]
        [string]$BlobName,

        [Parameter(Mandatory = $true)]
        [string]$Resource,

        $Headers
    )

    $SecretName = "BackupReplication$BackupType"

    try {
        # Only replicate when explicitly enabled for this scope.
        $Table = Get-CIPPTable -TableName 'Config'
        $Config = Get-CIPPAzDataTableEntity @Table -Filter "PartitionKey eq 'BackupReplication' and RowKey eq '$BackupType'"
        if (-not $Config -or $Config.Enabled -ne $true) {
            return
        }

        if ($env:AzureWebJobsStorage -eq 'UseDevelopmentStorage=true' -or $env:NonLocalHostAzurite -eq 'true') {
                $DevSecretsTable = Get-CIPPTable -tablename 'DevSecrets'
                $SasUrl = (Get-CIPPAzDataTableEntity @DevSecretsTable -Filter "PartitionKey eq 'BackupReplication$BackupType' and RowKey eq 'BackupReplication$BackupType'").SASUrl
            }
        else {
            $SasUrl = Get-CippKeyVaultSecret -Name $SecretName -AsPlainText
        }

        if ([string]::IsNullOrWhiteSpace($SasUrl)) {
            Write-LogMessage -headers $Headers -API 'BackupReplication' -message "$BackupType backup replication is enabled but no SAS URL is stored" -Sev 'Warning'
            return
        }

        # Insert the blob name into the container SAS URL, before the query string.
        $UrlParts = $SasUrl -split '\?', 2
        $BaseUrl = $UrlParts[0].TrimEnd('/')
        $Target = "$BaseUrl/$BlobName"
        $Target = if ($UrlParts.Count -gt 1 -and -not [string]::IsNullOrWhiteSpace($UrlParts[1])) { "$Target`?$($UrlParts[1])&" } else { "$Target`?" }

        $BlockIds = [System.Collections.Generic.List[string]]::new()
        $Copied = 0
        $Length = 1
        while ($Copied -lt $Length) {
            $Part = New-CIPPAzStorageRequest -Service 'blob' -Resource $Resource -Headers @{ 'x-ms-range' = "bytes=$Copied-$($Copied + 4MB - 1)" } -ErrorAction Stop
            # Content-Range: bytes <first>-<last>/<length>
            $Length = [long]($Part.Headers['Content-Range'] -split '/')[-1]
            $BlockId = [Convert]::ToBase64String([System.Text.Encoding]::ASCII.GetBytes($BlockIds.Count.ToString('000000')))
            $null = Invoke-CIPPRestMethod -Uri "$($Target)comp=block&blockid=$([uri]::EscapeDataString($BlockId))" -Method 'PUT' -Body $Part.Bytes -ContentType 'application/octet-stream'
            $BlockIds.Add($BlockId)
            $Copied += $Part.Length
        }
        $BlockList = '<?xml version="1.0" encoding="utf-8"?><BlockList>' + (@(foreach ($BlockId in $BlockIds) { "<Latest>$BlockId</Latest>" }) -join '') + '</BlockList>'
        $null = Invoke-CIPPRestMethod -Uri "$($Target)comp=blocklist" -Method 'PUT' -Body $BlockList -ContentType 'application/xml' -Headers @{ 'x-ms-blob-content-type' = 'application/gzip' }
        Write-LogMessage -headers $Headers -API 'BackupReplication' -message "Replicated $BackupType backup '$BlobName' to external storage" -Sev 'Debug'
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        Write-LogMessage -headers $Headers -API 'BackupReplication' -message "Failed to replicate $BackupType backup '$BlobName' to external storage: $($ErrorMessage.NormalizedError)" -Sev 'Error' -LogData $ErrorMessage
    }
}
