# A backup blob is gzipped JSON lines, uploaded in ~4 MiB blocks and committed only when the input ends,
# and read back a range at a time. The storage calls are faked with an in-memory blob.

BeforeAll {
    $BackendRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    Add-Type -Path (Join-Path $BackendRoot 'Shared/CIPPSharp/bin/CIPPSharp.dll')
    function New-CIPPAzStorageRequest { [CmdletBinding()] param($Service, $Resource, $Component, $QueryParams, $Method, $Body, $Headers, $ContentType, $ConnectionString) }
    . (Join-Path $BackendRoot 'Modules/CIPPCore/Public/Write-CIPPBackupBlob.ps1')
    . (Join-Path $BackendRoot 'Modules/CIPPCore/Public/Read-CIPPBackupBlob.ps1')

    function Mock-Storage {
        $script:Blocks = @{}
        $script:Committed = $null
        $script:BlobType = $null
        Mock New-CIPPAzStorageRequest {
            if ($QueryParams.comp -eq 'block') { $script:Blocks[$QueryParams.blockid] = $Body; return }
            if ($QueryParams.comp -eq 'blocklist') {
                $Stream = [System.IO.MemoryStream]::new()
                foreach ($Id in ([xml]$Body).BlockList.Latest) { $Stream.Write($script:Blocks[$Id], 0, $script:Blocks[$Id].Length) }
                $script:Committed = $Stream.ToArray()
                $script:BlobType = $Headers['x-ms-blob-content-type']
                return
            }
            # Ranged GET
            $null = $Headers['x-ms-range'] -match 'bytes=(\d+)-(\d+)'
            $First = [long]$Matches[1]
            $Last = [Math]::Min([long]$Matches[2], $script:Committed.Length - 1)
            $Bytes = [byte[]]$script:Committed[$First..$Last]
            [pscustomobject]@{ Bytes = $Bytes; Length = $Bytes.Length; Headers = @{ 'Content-Range' = "bytes $First-$Last/$($script:Committed.Length)" } }
        }
    }
}

Describe 'Write-CIPPBackupBlob and Read-CIPPBackupBlob' {
    BeforeEach { Mock-Storage }

    It 'writes one JSON line per object and reads the same rows back, across several blocks' {
        $Rows = foreach ($i in 1..3000) {
            [pscustomobject]@{ PartitionKey = 'p'; RowKey = "r$i"; Data = [Convert]::ToBase64String([System.Security.Cryptography.RandomNumberGenerator]::GetBytes(2000)); N = $i; When = [datetime]::new(2026, 1, 1, 0, 0, 0, [DateTimeKind]::Utc) }
        }
        $Rows | Write-CIPPBackupBlob -Resource 'c/b.ndjson.gz'

        $script:Blocks.Count | Should -BeGreaterThan 1
        $script:BlobType | Should -Be 'application/gzip'
        $Back = @(Read-CIPPBackupBlob -Resource 'c/b.ndjson.gz')
        $Back.Count | Should -Be 3000
        [CIPP.CippJson]::ToJson($Back, 10) | Should -BeExactly ([CIPP.CippJson]::ToJson(($Rows | ConvertTo-Json -Depth 10 -Compress | ConvertFrom-Json), 10))
    }

    It 'stores a gzip stream with one line per object' {
        [pscustomobject]@{ a = 1 }, 'text', [pscustomobject]@{ b = 'x' } | Write-CIPPBackupBlob -Resource 'c/b.ndjson.gz'
        $Reader = [System.IO.StreamReader]::new([System.IO.Compression.GZipStream]::new([System.IO.MemoryStream]::new($script:Committed), [System.IO.Compression.CompressionMode]::Decompress))
        $Reader.ReadToEnd() | Should -BeExactly "{`"a`":1}`n`"text`"`n{`"b`":`"x`"}`n"
    }

    It 'stores a readable file without a zero-byte block, which storage rejects, when there is no input' {
        & { } | Write-CIPPBackupBlob -Resource 'c/b.ndjson.gz'
        $script:Blocks.Values | ForEach-Object { $_.Length | Should -BeGreaterThan 0 }
        $script:Committed.Length | Should -BeGreaterThan 0
        @(Read-CIPPBackupBlob -Resource 'c/b.ndjson.gz').Count | Should -Be 0
    }

    It 'commits nothing when the input fails' {
        { & { [pscustomobject]@{ a = 1 }; throw 'source failed' } | Write-CIPPBackupBlob -Resource 'c/b.ndjson.gz' } | Should -Throw 'source failed'
        $script:Committed | Should -BeNullOrEmpty
    }

    It 'names an upload failure so a producer can tell it from its own errors' {
        Mock New-CIPPAzStorageRequest { throw 'storage down' } -ParameterFilter { $QueryParams.comp -eq 'block' }
        $Caught = $null
        try { [pscustomobject]@{ a = 1 } | Write-CIPPBackupBlob -Resource 'c/b.ndjson.gz' } catch { $Caught = $_ }
        $Caught.FullyQualifiedErrorId | Should -BeLike 'CIPPBackupUploadFailed*'
        $script:Committed | Should -BeNullOrEmpty
    }
}
