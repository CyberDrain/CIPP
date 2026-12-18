# A 'z-<Value>' run-state row (the raw mail records) can be tens of MB, so only a phase that names
# the value may download it; every other read, Score's unnamed read included, must leave it alone.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    Add-Type -Path (Join-Path $RepoRoot 'Shared/CIPPSharp/bin/CIPPSharp.dll')
    function Get-CIPPTable { param($TableName) @{} }
    function Get-CIPPAzDataTableEntity { param($Filter) }
    function Add-CIPPAzDataTableEntity { param($Entity, [switch]$Force) $script:Written = $Entity }
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/BEC/Get-CIPPBecRunState.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/BEC/Set-CIPPBecRunState.ps1')
    # the z- row as Set-CIPPBecRunState writes it
    Set-CIPPBecRunState -CaseId 'case-1' -Section 'z-MailRecords' -Values @{ MailRecords = @([pscustomobject]@{ Operation = 'Send'; AuditData = '{"ClientIP":"203.0.113.10:51234","Operation":"Send"}' }) }
    $script:MailRecordsData = $script:Written.Data
}

Describe 'Get-CIPPBecRunState' {
    BeforeEach {
        Mock Get-CIPPAzDataTableEntity {
            @(
                [pscustomobject]@{ RowKey = '00-Run'; Data = '{"UserName":"adele@contoso.com"}' }
                [pscustomobject]@{ RowKey = 'z-MailRecords'; Data = $script:MailRecordsData }
            ).Where({ $Filter -match "RowKey eq '$($_.RowKey)'" -or $_.RowKey -lt 'z' })
        }
    }

    It 'reads the mail records only when they are named' {
        $State = Get-CIPPBecRunState -CaseId 'case-1' -Name 'UserName', 'MailRecords'
        $State.MailRecords[0].Operation | Should -Be 'Send'
        $State.MailRecords[0].AuditData | Should -BeExactly '{"ClientIP":"203.0.113.10:51234","Operation":"Send"}'
        $State.UserName | Should -Be 'adele@contoso.com'
    }

    It 'round-trips every item of a large z- value' {
        $Records = @(for ($n = 0; $n -lt 3000; $n++) { [pscustomobject]@{ Identity = "r$n"; AuditData = "{`"Id`":$n,`"Text`":`"line\nbreak \u00e9`"}" } })
        Set-CIPPBecRunState -CaseId 'case-1' -Section 'z-MailRecords' -Values @{ MailRecords = $Records }
        $script:Written.Data.Length | Should -BeLessThan ([CIPP.CippJson]::ToJson(@{ MailRecords = $Records }, 20).Length / 4)
        $Data = $script:Written.Data
        Mock Get-CIPPAzDataTableEntity { [pscustomobject]@{ RowKey = 'z-MailRecords'; Data = $Data } }
        $State = Get-CIPPBecRunState -CaseId 'case-1' -Name 'MailRecords'
        [CIPP.CippJson]::ToJson(@($State.MailRecords), 20) | Should -BeExactly ([CIPP.CippJson]::ToJson($Records, 20))
    }

    It 'leaves them out of <Name>' -ForEach @(
        @{ Name = 'an unnamed read'; Names = $null }
        @{ Name = 'a read that names other values'; Names = @('UserName', 'MailActivity') }
    ) {
        $State = if ($Names) { Get-CIPPBecRunState -CaseId 'case-1' -Name $Names } else { Get-CIPPBecRunState -CaseId 'case-1' }
        $State.ContainsKey('MailRecords') | Should -BeFalse
        $State.UserName | Should -Be 'adele@contoso.com'
        Should -Invoke Get-CIPPAzDataTableEntity -Times 1 -Exactly -ParameterFilter { $Filter -notmatch 'z-MailRecords' }
    }
}
