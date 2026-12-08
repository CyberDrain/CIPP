# Pester tests for the branding report font: which uploads [CIPP.Reporting.ReportFont]::Inspect accepts,
# and how a report renders with one (embedded in place of Helvetica, characters it lacks replaced rather
# than failing the report, the watermark still lifted, and Helvetica whenever the font cannot be used).

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $Bin = Join-Path $RepoRoot 'Shared/CIPPSharp/bin'
    [void][System.Reflection.Assembly]::LoadFrom((Join-Path $Bin 'OfficeIMO.Core.dll'))
    [void][System.Reflection.Assembly]::LoadFrom((Join-Path $Bin 'OfficeIMO.Pdf.dll'))
    [void][System.Reflection.Assembly]::LoadFrom((Join-Path $Bin 'CIPPSharp.dll'))

    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Tools/ConvertTo-CippReportPdf.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Tools/Reporting/Format-CippReportDate.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Tools/Reporting/Get-CippReportDateFormat.ps1')
    function Get-CIPPBrandingSettings { @{} }
    function Get-CIPPBrandingPreset { param($Id, [switch]$SkipImageData) @() }
    function Get-CIPPImage {
        param([string]$PartitionKey, [string[]]$Id)
        $script:ImageReads += , "$PartitionKey/$($Id -join ',')"
        if ($PartitionKey -eq 'brandingFont' -and $script:StoredFonts.ContainsKey($Id[0])) { @{ id = $Id[0]; data = $script:StoredFonts[$Id[0]] } }
    }
    function Get-CIPPTextReplacement {
        param($TenantFilter, $Text, [switch]$EscapeForJson)
        $script:ReplacedTexts += , $Text
        $Text
    }

    $script:FontBytes = [System.IO.File]::ReadAllBytes((Join-Path $RepoRoot 'Tests/Fixtures/Fonts/CippTestSans-AsciiOnly.ttf'))
    $script:FontUrl = 'data:font/ttf;base64,' + [Convert]::ToBase64String($script:FontBytes)

    # A copy of the test font with one table's tag (or the first four bytes) replaced.
    function Get-PatchedFont {
        param([string]$Table, [string]$NewTag, [string]$Header)
        $Bytes = [byte[]]$script:FontBytes.Clone()
        if ($Header) { [System.Text.Encoding]::Latin1.GetBytes($Header).CopyTo($Bytes, 0) }
        if ($Table) {
            for ($i = 0; $i -lt (([int]$Bytes[4] -shl 8) -bor $Bytes[5]); $i++) {
                $Record = 12 + $i * 16
                if ([System.Text.Encoding]::Latin1.GetString($Bytes, $Record, 4) -eq $Table) {
                    [System.Text.Encoding]::Latin1.GetBytes($NewTag).CopyTo($Bytes, $Record)
                }
            }
        }
        return , $Bytes
    }

    function Get-InspectError {
        param([byte[]]$Bytes)
        try { [void][CIPP.Reporting.ReportFont]::Inspect($Bytes); return $null }
        catch { return $_.Exception.InnerException.Message }
    }

    function Get-BaseFontName {
        param([byte[]]$Pdf)
        return @([regex]::Matches([System.Text.Encoding]::Latin1.GetString($Pdf), '/BaseFont /(?:[A-Z]{6}\+)?([\w-]+)') | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)
    }

    $script:Blocks = @(
        @{ type = 'blank'; title = 'Summary'; content = '<p>Plain <strong>bold</strong> and <em>italic</em> text.</p><ul><li>one</li><li>two</li></ul>' }
        @{ type = 'scorecard'; title = 'Figures'; stats = @(@{ value = '12'; label = 'Users' }) }
    )
}

Describe 'ReportFont.Inspect' {
    It 'accepts a TrueType font and reports its name and weight' {
        $Info = [CIPP.Reporting.ReportFont]::Inspect($script:FontBytes)
        $Info.Name | Should -Be 'CippTestSans Regular'
        $Info.Weight | Should -Be 400
        $Info.Italic | Should -BeFalse
        $Info.ContentType | Should -Be 'font/ttf'
    }

    It 'rejects <Case>' -ForEach @(
        @{ Case = 'a web font'; Header = 'wOFF'; Expected = 'Web fonts' }
        @{ Case = 'a PostScript-outline OpenType font'; Header = 'OTTO'; Expected = 'PostScript \(CFF\)' }
        @{ Case = 'a font collection'; Header = 'ttcf'; Expected = 'font collection' }
        @{ Case = 'a file that is not a font'; Header = 'GIF8'; Expected = 'not a TrueType font' }
        @{ Case = 'a variable font'; Table = 'post'; NewTag = 'fvar'; Expected = 'variable font' }
        @{ Case = 'a damaged font'; Table = 'cmap'; NewTag = 'xmap'; Expected = 'could not be read' }
    ) {
        Get-InspectError (Get-PatchedFont -Header $Header -Table $Table -NewTag $NewTag) | Should -Match $Expected
    }

    It 'rejects a font whose licence forbids embedding' {
        $Bytes = [byte[]]$script:FontBytes.Clone()
        for ($i = 0; $i -lt (([int]$Bytes[4] -shl 8) -bor $Bytes[5]); $i++) {
            $Record = 12 + $i * 16
            if ([System.Text.Encoding]::Latin1.GetString($Bytes, $Record, 4) -eq 'OS/2') {
                $Offset = ([int]$Bytes[$Record + 8] -shl 24) -bor ([int]$Bytes[$Record + 9] -shl 16) -bor ([int]$Bytes[$Record + 10] -shl 8) -bor $Bytes[$Record + 11]
                $Bytes[$Offset + 8] = 0; $Bytes[$Offset + 9] = 2
            }
        }
        Get-InspectError $Bytes | Should -Match 'licence does not allow'
    }

    It 'rejects an empty file and one over 5MB' {
        Get-InspectError ([byte[]]@()) | Should -Match 'empty'
        Get-InspectError ([byte[]]::new(5MB + 1)) | Should -Match '5MB'
    }
}

Describe 'Rendering with a branding font' {
    BeforeEach {
        $script:ImageReads = @()
        $script:ReplacedTexts = @()
        $script:StoredFonts = @{ 'font-1' = $script:FontUrl }
    }

    It 'embeds the font in place of Helvetica and keeps Courier for code' {
        $Blocks = $script:Blocks + @(@{ type = 'database'; title = 'Raw'; format = 'json'; content = '[{"a":1}]' })
        $Fonts = Get-BaseFontName (ConvertTo-CippReportPdf -Blocks $Blocks -Branding @{ colour = '#0E4C92'; font = $script:FontUrl } -TenantName 'Contoso' -ReportName 'T')
        $Fonts | Should -Contain 'CippTestSans-Regular'
        $Fonts | Should -Contain 'CippTestSans-Bold'
        $Fonts | Should -Contain 'Courier'
        $Fonts | Should -Not -Contain 'Helvetica'
        $Fonts | Should -Not -Contain 'Helvetica-Bold'
    }

    It 'replaces characters the font has no glyph for instead of failing or dropping the font' {
        $Blocks = @(@{ type = 'blank'; title = "Caf$([char]0xE9) report"; content = "<p>$([char]0x20AC)5 $([char]0x2022) $([char]0x201C)quoted$([char]0x201D) $([char]0x2014) done$([char]0x2026)</p><ul><li>bullet</li></ul>" })
        $Branding = @{ colour = '#0E4C92'; font = $script:FontUrl; footerText = "Contoso $([char]0xB7) Confidential" }
        $Fonts = Get-BaseFontName (ConvertTo-CippReportPdf -Blocks $Blocks -Branding $Branding -TenantName "Soci$([char]0xE9)t$([char]0xE9)" -ReportName 'T')
        $Fonts | Should -Contain 'CippTestSans-Regular'
        $Fonts | Should -Not -Contain 'Helvetica'
    }

    It 'lifts and stacks the watermark written in the font (<Faces>)' -ForEach @(
        @{ Faces = 'regular only'; Bold = $null }
        @{ Faces = 'regular and bold'; Bold = 'bold' }
    ) {
        $Branding = @{ colour = '#0E4C92'; font = $script:FontUrl; watermarkText = 'Testing watermark'; watermarkEnabled = $true }
        if ($Bold) { $Branding.fontBold = $script:FontUrl }
        $Pdf = [System.Text.Encoding]::Latin1.GetString((ConvertTo-CippReportPdf -Blocks $script:Blocks -Branding $Branding -TenantName 'Contoso' -ReportName 'T'))
        $Streams = [regex]::Matches($Pdf, '(?s)<< /Length (\d+) >>\s*stream\n(.*?)\nendstream') | ForEach-Object { $_.Groups[2].Value }
        $Marked = @($Streams | Where-Object { $_ -match '0\.707 0\.707 -0\.707 0\.707' })
        $Marked.Count | Should -BeGreaterOrEqual 1
        foreach ($Data in $Marked) {
            $Data.TrimEnd() | Should -Match 'Tj\s*(EMC\s*)?ET\s*Q$'
            # two lines of two-byte glyph ids, the second a 1.1x line under the first
            $Data | Should -Match '<(?:[0-9A-F]{4}){7}> Tj\n-?[\d.]+ -79\.2 Td <(?:[0-9A-F]{4}){9}> Tj'
        }
    }

    It 'renders in Helvetica when the font cannot be used' {
        $Branding = @{ colour = '#0E4C92'; font = 'data:font/ttf;base64,' + [Convert]::ToBase64String([byte[]](1..64)) }
        Get-BaseFontName (ConvertTo-CippReportPdf -Blocks $script:Blocks -Branding $Branding) | Should -Contain 'Helvetica'
    }

    It 'reads the font and its bold face by id from the font gallery' {
        $script:StoredFonts['font-2'] = $script:FontUrl
        $Fonts = Get-BaseFontName (ConvertTo-CippReportPdf -Blocks $script:Blocks -Branding ([pscustomobject]@{ colour = '#0E4C92'; fontImageId = 'font-1'; fontBoldImageId = 'font-2' }))
        $script:ImageReads | Should -Be @('brandingFont/font-1', 'brandingFont/font-2')
        $Fonts | Should -Contain 'CippTestSans-Regular'
        $Fonts | Should -Not -Contain 'Helvetica'
    }

    It 'renders in Helvetica when the selected font has been deleted' {
        Get-BaseFontName (ConvertTo-CippReportPdf -Blocks $script:Blocks -Branding @{ colour = '#0E4C92'; fontImageId = 'gone' }) | Should -Contain 'Helvetica'
    }

    It 'ignores a bold face without a regular one' {
        ConvertTo-CippReportPdf -Blocks $script:Blocks -Branding @{ colour = '#0E4C92'; fontBoldImageId = 'font-1' } | Out-Null
        $script:ImageReads.Count | Should -Be 0
    }

    It 'keeps the font data out of the %variable% replacement' {
        $Branding = [pscustomobject]@{ colour = '#0E4C92'; fontImageId = 'font-1'; footerText = '%tenantname% report' }
        $Fonts = Get-BaseFontName (ConvertTo-CippReportPdf -Blocks $script:Blocks -Branding $Branding -TenantName 'Contoso' -TenantFilter 'contoso.onmicrosoft.com')
        $script:ReplacedTexts.Count | Should -BeGreaterThan 0
        foreach ($Text in $script:ReplacedTexts) { $Text | Should -Not -Match 'base64' }
        $Fonts | Should -Contain 'CippTestSans-Regular'
    }
}
