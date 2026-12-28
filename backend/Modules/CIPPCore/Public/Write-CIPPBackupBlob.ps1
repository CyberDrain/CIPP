function Write-CIPPBackupBlob {
    <#
    .SYNOPSIS
        Writes the objects piped to it to a blob as gzipped JSON, one object per line.
    .DESCRIPTION
        The gzip output is uploaded in blocks of about 4 MiB while the input streams in, and the blob is
        committed with Put Block List only when the input ends. A run that fails part way commits nothing:
        its uncommitted blocks expire on their own. Read the blob back with Read-CIPPBackupBlob.
        Every failure here is thrown with the error id CIPPBackupUploadFailed: it reaches a producer's own
        try/catch, and the id lets the producer rethrow it rather than treat it as its own error.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        # container/blob, e.g. cipp-backups/CIPPBackup_2026-12-15-0100.ndjson.gz
        [Parameter(Mandatory = $true)]
        [string]$Resource,

        [Parameter(ValueFromPipeline = $true)]
        $InputObject,

        [string]$ConnectionString = $env:AzureWebJobsStorage
    )

    begin {
        $Buffer = [System.IO.MemoryStream]::new()
        $Lines = [System.IO.StreamWriter]::new([System.IO.Compression.GZipStream]::new($Buffer, [System.IO.Compression.CompressionLevel]::Optimal, $true), [System.Text.UTF8Encoding]::new($false))
        $Lines.NewLine = "`n"
        $BlockIds = [System.Collections.Generic.List[string]]::new()
        $IsEmpty = $true
        $SendBlock = {
            $BlockId = [Convert]::ToBase64String([System.Text.Encoding]::ASCII.GetBytes($BlockIds.Count.ToString('000000')))
            try {
                $null = New-CIPPAzStorageRequest -Service 'blob' -Resource $Resource -Method 'PUT' -QueryParams @{ comp = 'block'; blockid = $BlockId } -Body $Buffer.ToArray() -ContentType 'application/octet-stream' -ConnectionString $ConnectionString -ErrorAction Stop
            } catch {
                $PSCmdlet.ThrowTerminatingError([System.Management.Automation.ErrorRecord]::new($_.Exception, 'CIPPBackupUploadFailed', 'WriteError', $Resource))
            }
            $BlockIds.Add($BlockId)
            $Buffer.SetLength(0)
        }
    }

    process {
        $IsEmpty = $false
        try {
            $Line = [CIPP.CippJson]::ToJson($InputObject, 100) ?? (ConvertTo-Json -InputObject $InputObject -Depth 100 -Compress -ErrorAction Stop)
            $Lines.WriteLine($Line)
        } catch {
            $PSCmdlet.ThrowTerminatingError([System.Management.Automation.ErrorRecord]::new($_.Exception, 'CIPPBackupUploadFailed', 'WriteError', $Resource))
        }
        if ($Buffer.Length -ge 4MB) { . $SendBlock }
    }

    end {
        # Without input the gzip stream is zero bytes, a block storage rejects. Readers skip a blank line.
        if ($IsEmpty) { $Lines.WriteLine() }
        # Closing the writer ends the gzip stream; the buffer stays open for the last block.
        $Lines.Dispose()
        . $SendBlock
        $BlockList = '<?xml version="1.0" encoding="utf-8"?><BlockList>' + (@(foreach ($BlockId in $BlockIds) { "<Latest>$BlockId</Latest>" }) -join '') + '</BlockList>'
        try {
            # application/gzip and no Content-Encoding: the REST client would otherwise decompress it on download.
            $null = New-CIPPAzStorageRequest -Service 'blob' -Resource $Resource -Method 'PUT' -QueryParams @{ comp = 'blocklist' } -Body $BlockList -ContentType 'application/xml' -Headers @{ 'x-ms-blob-content-type' = 'application/gzip' } -ConnectionString $ConnectionString -ErrorAction Stop
        } catch {
            $PSCmdlet.ThrowTerminatingError([System.Management.Automation.ErrorRecord]::new($_.Exception, 'CIPPBackupUploadFailed', 'WriteError', $Resource))
        }
    }

    clean {
        if ($Lines) { $Lines.Dispose() }
        if ($Buffer) { $Buffer.Dispose() }
    }
}
