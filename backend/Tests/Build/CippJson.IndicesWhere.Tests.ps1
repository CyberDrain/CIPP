# JsonRecordIndex.IndicesWhere: the positions of the records whose indexed field is one of the given values.

BeforeAll {
    Add-Type -Path (Join-Path (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)) 'Shared/CIPPSharp/bin/CIPPSharp.dll') -ErrorAction SilentlyContinue
    $script:Json = '[{"Id":"a","Operation":"UserLoggedIn"},{"Id":"b","Operation":"FileAccessed"},{"Id":"c","Operation":"userloggedin"},{"Id":"d"},{"Id":"e","Operation":"New-InboxRule"}]'
}

Describe 'JsonRecordIndex.IndicesWhere' {
    It 'returns the positions of the records with one of the values, in order and ignoring case' {
        $Index = [CIPP.CippJson]::IndexRecords($script:Json, [string[]]@('Operation', 'Id'))
        $Index.IndicesWhere(0, [string[]]@('UserLoggedIn', 'New-InboxRule')) | Should -Be @(0, 2, 4)
    }

    It 'returns nothing for no values, a value no record has, or a record without the field' {
        $Index = [CIPP.CippJson]::IndexRecords($script:Json, [string[]]@('Operation', 'Id'))
        @($Index.IndicesWhere(0, [string[]]@())) | Should -HaveCount 0
        @($Index.IndicesWhere(0, [string[]]@('Nothing'))) | Should -HaveCount 0
        @($Index.IndicesWhere(0, [string[]]@(''))) | Should -HaveCount 0
    }

    It 'reads any indexed field' {
        $Index = [CIPP.CippJson]::IndexRecords($script:Json, [string[]]@('Operation', 'Id'))
        $Index.IndicesWhere(1, [string[]]@('b', 'd')) | Should -Be @(1, 3)
    }
}
