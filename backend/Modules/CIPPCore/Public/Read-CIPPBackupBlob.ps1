function Read-CIPPBackupBlob {
    <#
    .SYNOPSIS
        Reads a backup blob written by Write-CIPPBackupBlob, emitting one object per line.
    .DESCRIPTION
        The blob is downloaded in 4 MiB ranges into a temporary file that is deleted when the read ends,
        then decompressed from it one line at a time, so neither the blob nor its content is held in memory.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        # container/blob
        [Parameter(Mandatory = $true)]
        [string]$Resource,

        [string]$ConnectionString = $env:AzureWebJobsStorage
    )

    $File = [System.IO.FileStream]::new([System.IO.Path]::GetTempFileName(), [System.IO.FileMode]::Open, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None, 81920, [System.IO.FileOptions]::DeleteOnClose)
    $Reader = $null
    try {
        $Length = 1
        while ($File.Length -lt $Length) {
            $Part = New-CIPPAzStorageRequest -Service 'blob' -Resource $Resource -Headers @{ 'x-ms-range' = "bytes=$($File.Length)-$($File.Length + 4MB - 1)" } -ConnectionString $ConnectionString -ErrorAction Stop
            $File.Write($Part.Bytes, 0, $Part.Length)
            # Content-Range: bytes <first>-<last>/<length>
            $Length = [long]($Part.Headers['Content-Range'] -split '/')[-1]
        }
        $File.Position = 0
        $Reader = [System.IO.StreamReader]::new([System.IO.Compression.GZipStream]::new($File, [System.IO.Compression.CompressionMode]::Decompress, $true))
        while ($null -ne ($Line = $Reader.ReadLine())) {
            if ($Line) { [CIPP.CippJson]::ConvertFromJson($Line) }
        }
    } finally {
        if ($Reader) { $Reader.Dispose() }
        $File.Dispose()
    }
}
