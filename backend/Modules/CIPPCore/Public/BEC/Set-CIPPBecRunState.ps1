function Set-CIPPBecRunState {
    <#
    .SYNOPSIS
        Saves what one phase of a BEC investigation collected, for the phases after it.
    .DESCRIPTION
        Every phase of a run is its own job, so what a phase collects is handed to the later ones
        through the BecRunState table: one row per phase (PartitionKey = case id, RowKey = the
        phase's order and key) holding its values as JSON. Get-CIPPBecRunState reads them back.
        A section named 'z-<Value>' holds one large value, gzipped one item per line, that is read only
        when asked for by name.
        -Clear deletes every row of the case (the start of a run and the end of the last phase).
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding(SupportsShouldProcess = $true)]
    param(
        [Parameter(Mandatory = $true)][string]$CaseId,
        [string]$Section,
        [hashtable]$Values,
        [switch]$Clear
    )

    $Table = Get-CIPPTable -TableName 'BecRunState'
    if (-not $PSCmdlet.ShouldProcess($CaseId, $(if ($Clear) { 'Clear BEC run state' } else { "Save BEC run state $Section" }))) { return }
    if ($Clear) {
        # key-only projection: raw head and part rows, which the remover deletes without reassembly
        $Rows = @(Get-CIPPAzDataTableEntity @Table -Filter "PartitionKey eq '$($CaseId -replace "'", "''")'" -Property PartitionKey, RowKey)
        if ($Rows.Count -gt 0) { $null = Remove-CIPPAzDataTableEntity @Table -Entity $Rows -Force }
        return
    }
    if ($Section -like 'z-*') {
        # gzip, one item per line: the value is never held as one JSON string, and stores about a tenth of the size
        $Buffer = [System.IO.MemoryStream]::new()
        $Writer = [System.IO.StreamWriter]::new([System.IO.Compression.GZipStream]::new($Buffer, [System.IO.Compression.CompressionLevel]::Optimal, $true), [System.Text.UTF8Encoding]::new($false))
        try {
            foreach ($Item in $Values[$Section.Substring(2)]) {
                $Line = [CIPP.CippJson]::ToJson($Item, 20)
                if ($null -eq $Line) { throw "BEC run state $Section holds a value that cannot be written as JSON" }
                $Writer.WriteLine($Line)
            }
        } finally { $Writer.Dispose() }
        $Data = [System.Convert]::ToBase64String($Buffer.GetBuffer(), 0, [int]$Buffer.Length)
    } else {
        $Data = [CIPP.CippJson]::ToJson($Values, 20)
        if ($null -eq $Data) { throw "BEC run state $Section holds a value that cannot be written as JSON" }
    }
    Add-CIPPAzDataTableEntity @Table -Entity @{
        PartitionKey = $CaseId
        RowKey       = $Section
        Data         = $Data
    } -Force
}
