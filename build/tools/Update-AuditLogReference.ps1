<#
.SYNOPSIS
    Regenerates the audit log reference the alert schema is tested against.

.DESCRIPTION
    Writes backend\Tests\Webhooks\Fixtures\AuditLogReference.json from Microsoft's documentation:
    - operations: every Operation in the activity tables of "Audit log activities" (Purview), with its friendly name
      and section, plus the alert and DLP operations the Office 365 Management Activity API schema lists.
    - enums: the AuditLogRecordType, User Type and LogonType tables of the Office 365 Management Activity API schema.
    - observed: operations seen in real audit records. Microsoft's activity list leaves out, or names differently,
      many Entra operations (it lists "AddMemberToGroup." where records say "Add member to group."), so an operation
      only counts as known when one of the two lists has it. Entries already in the file are kept; -Records adds more.

    AuditLogSchema.Reference.Tests.ps1 checks frontend\src\data\AuditLogSchema.json and AuditLogTemplates.json
    against this file, so refresh it when Microsoft changes either page or when a new operation is confirmed.

.PARAMETER Records
    JSON Lines files of real audit records (Management Activity feed records, or Graph auditLog records with the raw
    record in auditData). Their Operation and RecordType are added to observed.

.EXAMPLE
    .\Update-AuditLogReference.ps1
    .\Update-AuditLogReference.ps1 -Records .\feed-20261221.jsonl
#>

[CmdletBinding()]
param(
    [string[]]$Records = @()
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$OutPath = Join-Path $PSScriptRoot '../../backend/Tests/Webhooks/Fixtures/AuditLogReference.json'
$SchemaUrl = 'https://raw.githubusercontent.com/MicrosoftDocs/office-365-management-api/live/office-365-management-api/office-365-management-activity-api-schema.md'
$ActivitiesUrl = 'https://learn.microsoft.com/en-us/purview/audit-log-activities'

$Schema = (Invoke-WebRequest -Uri $SchemaUrl -UseBasicParsing).Content -split "`r?`n"
$Enums = [ordered]@{}
foreach ($Name in 'AuditLogRecordType', 'User Type', 'LogonType') {
    $Start = [array]::FindIndex($Schema, [Predicate[string]] { param($Line) $Line.StartsWith("### Enum: $Name ") })
    if ($Start -lt 0) { throw "Enum '$Name' not found in the schema page" }
    $Rows = for ($i = $Start + 1; $i -lt $Schema.Count -and $Schema[$i] -notmatch '^#{1,3} '; $i++) {
        $Line = $Schema[$i] -replace '\[([^\]]*)\]\([^)]*\)', '$1'
        if ($Line -match '^\|\s*(\d+)\s*\|\s*([^|]*?)\s*\|\s*(.*?)\s*\|\s*$') {
            [ordered]@{ value = [int]$Matches[1]; name = $Matches[2]; description = $Matches[3] }
        }
    }
    if (@($Rows).Count -eq 0) { throw "Enum '$Name' has no rows" }
    $Enums[$Name -replace ' ', ''] = @($Rows)
}

$Html = (Invoke-WebRequest -Uri $ActivitiesUrl -UseBasicParsing).Content
$Text = { param($Cell) [System.Net.WebUtility]::HtmlDecode(($Cell -replace '<br\s*/?>', "`n" -replace '<[^>]+>', '')).Trim() }
$Seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
$Operations = foreach ($Part in $Html -split '(?=<h2[^>]*>)') {
    $Section = if ($Part -match '^<h2[^>]*>([\s\S]*?)</h2>') { & $Text $Matches[1] } else { '' }
    foreach ($Table in [regex]::Matches($Part, '<table[\s\S]*?</table>')) {
        $Heads = @(foreach ($Th in [regex]::Matches($Table.Value, '<th[^>]*>([\s\S]*?)</th>')) { & $Text $Th.Groups[1].Value })
        $Column = [array]::IndexOf($Heads, 'Operation')
        if ($Column -lt 0) { continue }
        foreach ($Row in [regex]::Matches($Table.Value, '<tr[\s\S]*?</tr>')) {
            $Cells = @(foreach ($Td in [regex]::Matches($Row.Value, '<td[^>]*>([\s\S]*?)</td>')) { & $Text $Td.Groups[1].Value })
            if ($Cells.Count -le $Column) { continue }
            foreach ($Operation in $Cells[$Column] -split '\n|,\s+') {
                $Operation = $Operation.Trim()
                if ($Operation -and $Seen.Add($Operation)) { [pscustomobject]@{ operation = $Operation; name = $Cells[0]; section = $Section } }
            }
        }
    }
}
if (@($Operations).Count -lt 1000) { throw "Only $(@($Operations).Count) operations parsed from the activities page" }

# The schema page introduces its alert and DLP lists with "... stored as the value of the Operation property".
$Section = ''
$InList = $false
$SchemaOperations = @(foreach ($Line in $Schema) {
        if ($Line -match '^#+ (.+)') {
            $Section = $Matches[1].Trim()
            $InList = $false
        } elseif ($Line -match 'value of the Operation property') {
            $InList = $true
        } elseif ($InList -and $Line -match '^- \*\*(\w+)\*\*:') {
            [pscustomobject]@{ operation = $Matches[1]; name = $Matches[1]; section = $Section }
        }
    })
$SchemaNames = @($SchemaOperations | ForEach-Object { $_.operation })
if ('AlertTriggered' -notin $SchemaNames -or 'DlpRuleMatch' -notin $SchemaNames) { throw 'Alert or DLP operations not found in the schema page' }
$Operations = @($Operations) + @($SchemaOperations | Where-Object { $Seen.Add($_.operation) })

$Observed = [ordered]@{}
if (Test-Path $OutPath) {
    foreach ($Entry in (Get-Content $OutPath -Raw | ConvertFrom-Json).observed) { $Observed[$Entry.operation] = $Entry.recordType }
}
foreach ($File in $Records) {
    foreach ($Line in [System.IO.File]::ReadLines((Resolve-Path $File))) {
        if (-not $Line) { continue }
        $Record = $Line | ConvertFrom-Json
        $Raw = if ($Record.PSObject.Properties['auditData']) { $Record.auditData } else { $Record }
        if ($Raw.Operation -and -not $Observed.Contains([string]$Raw.Operation)) { $Observed[[string]$Raw.Operation] = [int]$Raw.RecordType }
    }
}

$Reference = [ordered]@{
    description = 'Audit log operations and enums from Microsoft''s documentation, plus operations confirmed in real audit records. Generated by build/tools/Update-AuditLogReference.ps1; read by AuditLogSchema.Reference.Tests.ps1.'
    sources     = [ordered]@{ operations = @($ActivitiesUrl, $SchemaUrl); enums = $SchemaUrl }
    enums       = $Enums
    observed    = @(foreach ($Key in $Observed.Keys | Sort-Object) { [ordered]@{ operation = $Key; recordType = $Observed[$Key] } })
    operations  = @($Operations | Sort-Object { $_.operation })
}
($Reference | ConvertTo-Json -Depth 6) + "`n" | Set-Content -Path $OutPath -Encoding utf8NoBOM -NoNewline
Write-Host "$(@($Operations).Count) documented operations, $($Observed.Count) observed, enums: $(($Enums.Keys | ForEach-Object { "$_ $($Enums[$_].Count)" }) -join ', ')"
