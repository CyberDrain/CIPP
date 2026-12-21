# The operations and enum values the alert builder offers (frontend/src/data/AuditLogSchema.json) and the operations
# the presets use (AuditLogTemplates.json), checked against Fixtures/AuditLogReference.json: the operations and enums
# Microsoft documents, plus operations seen in real audit records, which Microsoft's list misses or names differently
# for much of Entra. A rule on an operation that never appears in a record never fires. Refresh the reference with
# build/tools/Update-AuditLogReference.ps1.

BeforeDiscovery {
    $DataPath = Join-Path (Split-Path -Parent (Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath)))) 'frontend/src/data'
    $Schema = Get-Content (Join-Path $DataPath 'AuditLogSchema.json') -Raw | ConvertFrom-Json
    $Templates = Get-Content (Join-Path $DataPath 'AuditLogTemplates.json') -Raw | ConvertFrom-Json
    $Reference = Get-Content (Join-Path $PSScriptRoot 'Fixtures/AuditLogReference.json') -Raw | ConvertFrom-Json

    $OperationCases = foreach ($Entry in $Schema.'List:Operation') { @{ Operation = [string]$Entry.value } }
    $PresetCases = foreach ($Template in $Templates) {
        foreach ($Condition in $Template.template.conditions) {
            if ($Condition.Property.value -ne 'List:Operation') { continue }
            foreach ($Value in @($Condition.Input)) {
                @{ Preset = $Template.value; Operation = [string]$Value.value; Like = $Condition.Operator.value -eq 'like' }
            }
        }
    }
    $EnumLists = @{ AuditLogRecordType = 'List:AuditLogRecordType'; UserType = 'List:UserType'; LogonType = 'List:LogonType' }
    $DocumentedCases = foreach ($Enum in $EnumLists.Keys) {
        foreach ($Row in $Reference.enums.$Enum) { @{ List = $EnumLists[$Enum]; Enum = $Enum; Value = [int]$Row.value; Name = $Row.name } }
    }
    $OfferedCases = foreach ($Enum in $EnumLists.Keys) {
        foreach ($Entry in $Schema.($EnumLists[$Enum])) { @{ List = $EnumLists[$Enum]; Enum = $Enum; Value = [int]$Entry.value; Name = $Entry.Membername } }
    }
}

BeforeAll {
    $DataPath = Join-Path (Split-Path -Parent (Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath)))) 'frontend/src/data'
    $script:Schema = Get-Content (Join-Path $DataPath 'AuditLogSchema.json') -Raw | ConvertFrom-Json
    $script:Reference = Get-Content (Join-Path $PSScriptRoot 'Fixtures/AuditLogReference.json') -Raw | ConvertFrom-Json
    $script:Observed = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($Entry in $script:Reference.observed) { [void]$script:Observed.Add($Entry.operation) }
    $script:Known = [System.Collections.Generic.HashSet[string]]::new($script:Observed, [System.StringComparer]::OrdinalIgnoreCase)
    foreach ($Entry in $script:Reference.operations) { [void]$script:Known.Add($Entry.operation) }
}

Describe 'Audit log schema against Microsoft''s reference and real records' {
    It 'the reference parsed both Microsoft pages' {
        @($script:Reference.operations).Count | Should -BeGreaterThan 1000
        @($script:Reference.enums.AuditLogRecordType).Count | Should -BeGreaterThan 200
    }

    It 'operation <Operation> is seen in a real record' -ForEach $OperationCases {
        $script:Known.Contains($Operation) | Should -BeTrue -Because 'an operation neither documented nor seen in a record never matches'
        if (-not $script:Observed.Contains($Operation)) {
            Set-ItResult -Skipped -Because 'Microsoft documents it, but no real record has confirmed it yet (add one with Update-AuditLogReference.ps1 -Records)'
        }
    }

    It 'preset <Preset> uses known operation <Operation>' -ForEach $PresetCases {
        $Seen = if ($Like) { @($script:Observed).Where({ $_ -like $Operation }, 'First').Count -gt 0 } else { $script:Observed.Contains($Operation) }
        $Documented = if ($Like) { @($script:Known).Where({ $_ -like $Operation }, 'First').Count -gt 0 } else { $script:Known.Contains($Operation) }
        $Documented | Should -BeTrue
        if (-not $Seen) { Set-ItResult -Skipped -Because 'Microsoft documents it, but no real record has confirmed it yet' }
    }

    It '<List> offers <Value> <Name>' -ForEach $DocumentedCases {
        $Entry = @($script:Schema.$List).Where({ $_.value -eq $Value }, 'First')
        $Entry.Count | Should -Be 1 -Because "Microsoft documents $Enum $Value"
        $Entry[0].Membername | Should -BeExactly $Name
    }

    It '<List> value <Value> <Name> is documented' -ForEach $OfferedCases {
        @($script:Reference.enums.$Enum).Where({ $_.value -eq $Value }, 'First').Count | Should -Be 1
    }
}
