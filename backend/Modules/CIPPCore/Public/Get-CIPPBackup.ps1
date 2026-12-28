function Get-CIPPBackup {
    <#
    .SYNOPSIS
        Lists backup rows, or reads one by -Name.
    .DESCRIPTION
        BlobResourcePath on a row is the backup's container/blob path. A backup blob ending .gz is gzipped JSON
        lines and is never downloaded here: read it with Read-CIPPBackupBlob. An older .json blob is downloaded
        into Backup only when the backup is asked for by -Name.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param (
        [string]$Type = 'CIPP',
        [string]$TenantFilter,
        [string]$Name,
        [switch]$NameOnly
    )

    try {
        Write-Information "Getting backup for $Type | TenantFilter: $TenantFilter | Name: $Name | NameOnly: $NameOnly"
        $Type = ConvertTo-CIPPODataFilterValue -Value $Type -Type 'String'

        $Table = Get-CippTable -tablename "$($Type)Backup"

        $Conditions = [System.Collections.Generic.List[string]]::new()
        $Conditions.Add("PartitionKey eq '$($Type)Backup'")

        if ($Name) {
            $Name = ConvertTo-CIPPODataFilterValue -Value $Name -Type 'String'
            $Conditions.Add("(RowKey eq '$($Name)' or OriginalEntityId eq '$($Name)')")
        }

        if ($NameOnly.IsPresent) {
            $Table.Property = @('PartitionKey', 'RowKey', 'Timestamp', 'BackupIsBlob', 'BackupItems', 'customerId')
        }

        if ($TenantFilter -and $TenantFilter -ne 'AllTenants') {
            # Keyed '<domain>_<date>' with the domain of that day: only the customerId finds a backup from before a domain change
            $TenantKeys = Get-CIPPTenantPartitionKey -TenantFilter $TenantFilter
            $TenantConditions = @(
                foreach ($Key in $TenantKeys.All) {
                    $SafeKey = ConvertTo-CIPPODataFilterValue -Value $Key -Type 'String'
                    # Without the '_', example.com also matches example.com.au
                    "(RowKey gt '$($SafeKey)_' and RowKey lt '$($SafeKey)_~')"
                }
                "customerId eq '$(ConvertTo-CIPPODataFilterValue -Value $TenantKeys.Primary -Type 'String')'"
            )
            $Conditions.Add("($($TenantConditions -join ' or '))")
        }

        $Filter = $Conditions -join ' and '
        $Table.Filter = $Filter
        Write-Information "Constructed filter: $Filter"
        $Info = Get-CIPPAzDataTableEntity @Table
        if ($TenantKeys.Tenant) {
            # A domain can move between tenants, so a customerId on the backup outranks the domain in its key
            $Info = $Info | Where-Object { -not $_.customerId -or $_.customerId -eq $TenantKeys.Primary }
        }

        if ($NameOnly.IsPresent) {
            return @($Info | Where-Object { $_.RowKey -notmatch '-part[0-9]+$' })
        }

        foreach ($item in $Info) {
            $blobPath = $null
            $b = $item.Backup
            if ($b -is [string] -and ($b -like 'https://*' -or $b -like 'http://*')) {
                # http://host:10000/devstoreaccount1/container/blob (Azurite) or https://account.blob.core.windows.net/container/blob
                $blobPath = if ($b -like '*:10000/*') { (($b -split ':10000/', 2)[1] -split '/', 2)[-1] } else { ($b -split '.blob.core.windows.net/', 2)[-1] }
                if ($Name -and $blobPath -notlike '*.gz') {
                    try {
                        $blobResponse = New-CIPPAzStorageRequest -Service 'blob' -Resource $blobPath -Method 'GET' -ConnectionString $env:AzureWebJobsStorage -ErrorAction Stop
                        $item.Backup = [System.Text.Encoding]::UTF8.GetString($blobResponse.Bytes)
                    } catch {
                        Write-Warning "Error fetching backup from blob storage: $($_.Exception.Message)"
                    }
                }
            }
            $item | Add-Member -NotePropertyMembers ([ordered]@{
                    BackupIsBlobLink = $null -ne $blobPath
                    BlobResourcePath = $blobPath
                }) -Force
        }
        return $Info
    } catch {
        Write-Error "Error in Get-CIPPBackup: $($_.Exception.Message)"
        Write-Information $_.InvocationInfo.PositionMessage
    }
}
