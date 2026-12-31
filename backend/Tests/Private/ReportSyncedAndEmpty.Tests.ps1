# A tenant that was synced and has none is an empty report. Only a tenant that was never synced gets the
# "sync first" message; the count row tells the two apart.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    foreach ($Name in 'MailboxRules', 'Teams', 'TeamsVoice', 'IntuneReusableSettings') { . (Join-Path $RepoRoot "Modules/CIPPCore/Public/Get-CIPP$($Name)Report.ps1") }

    function Write-LogMessage { param([Parameter(ValueFromRemainingArguments)]$Rest) }
    function Get-CippException { param($Exception) }
    function Get-CIPPDbItem {
        param($TenantFilter, $Type, [switch]$ByTenant, [switch]$CountsOnly)
        if ($ByTenant) { return [ordered]@{} }
        if ($script:Synced) { [pscustomobject]@{ PartitionKey = 'contoso.com'; RowKey = "$Type-Count"; DataCount = 0; Timestamp = [DateTimeOffset]::UtcNow } }
    }
}

Describe 'Get-CIPP<_>Report with no cached items' -ForEach @('MailboxRules', 'Teams', 'TeamsVoice', 'IntuneReusableSettings') {
    It 'returns an empty list when the tenant was synced' {
        $script:Synced = $true
        @(& "Get-CIPP$($_)Report" -TenantFilter 'contoso.com').Count | Should -Be 0
    }

    It 'asks for a sync when the tenant never was' {
        $script:Synced = $false
        { & "Get-CIPP$($_)Report" -TenantFilter 'contoso.com' } | Should -Throw '*first.'
    }
}
