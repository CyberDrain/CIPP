# With $top set, Microsoft's Defender alert and incident lists return one page and no link to the next one.

BeforeAll {
    $BackendRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $script:Reads = @(Get-ChildItem -Path (Join-Path $BackendRoot 'Modules') -Filter '*.ps1' -File -Recurse |
            Select-String -Pattern 'security/(alerts_v2|incidents)')
}

Describe 'Defender alert and incident reads' {
    It 'finds the reads' {
        $script:Reads.Count | Should -BeGreaterThan 0
    }

    It 'never set a page size, which would drop every row after the first page' {
        @($script:Reads.Where({ $_.Line -match '\$top=' }).ForEach({ "$($_.Filename):$($_.LineNumber)" })) | Should -BeNullOrEmpty
    }
}
