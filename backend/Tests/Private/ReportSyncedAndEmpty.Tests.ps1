# A tenant that was synced and has none is an empty report. Only a tenant that was never synced gets the
# "sync first" message; the count row tells the two apart.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    Get-ChildItem (Join-Path $RepoRoot 'Modules/CIPPCore/Public') -Filter 'Get-CIPP*Report.ps1' | ForEach-Object { . $_.FullName }

    function Write-LogMessage { param([Parameter(ValueFromRemainingArguments)]$Rest) }
    function Get-CippException { param($Exception) }
    function Get-CIPPDbItem {
        param($TenantFilter, $Type, [switch]$ByTenant, [switch]$CountsOnly)
        if ($ByTenant) { return [ordered]@{} }
        if ($script:Synced) { [pscustomobject]@{ PartitionKey = 'contoso.com'; RowKey = "$Type-Count"; DataCount = 0; Timestamp = [DateTimeOffset]::UtcNow } }
    }
    # The page read drops count rows, so a synced tenant with none looks like a tenant never synced
    function Get-CIPPDbItemPage { [pscustomobject]@{ Items = @(); NextToken = $null } }
}

Describe 'Get-CIPP<_>Report with no cached items' -ForEach @(
    'MailboxRules', 'Teams', 'TeamsVoice', 'IntuneReusableSettings', 'AssignmentFilter', 'IntuneAppProtectionPolicy',
    'IntuneApplication', 'IntuneCompliancePolicy', 'IntuneScript', 'TeamsActivity', 'GuestUsers', 'TenantAllowBlockList',
    'Groups', 'GroupUsage', 'MFAState', 'Mailboxes', 'MailboxForwarding', 'SharedMailboxAccountEnabled',
    'MailboxPermission', 'CalendarPermission', 'OneDriveUsage', 'SharePointSiteUsage'
) {
    It 'returns an empty list when the tenant was synced' {
        $script:Synced = $true
        @(& "Get-CIPP$($_)Report" -TenantFilter 'contoso.com').Count | Should -Be 0
    }

    It 'asks for a sync when the tenant never was' {
        $script:Synced = $false
        { & "Get-CIPP$($_)Report" -TenantFilter 'contoso.com' } | Should -Throw '*ync*first*'
    }
}

Describe 'Get-CIPP<_>Report paged with no cached items' -ForEach @('GuestUsers', 'Groups', 'MFAState', 'Mailboxes') {
    It 'returns an empty first page when the tenant was synced' {
        $script:Synced = $true
        $Page = & "Get-CIPP$($_)Report" -TenantFilter 'contoso.com' -PageSize 100
        @($Page.Items).Count | Should -Be 0
        $Page.NextToken | Should -BeNullOrEmpty
    }

    It 'asks for a sync when the tenant never was' {
        $script:Synced = $false
        { & "Get-CIPP$($_)Report" -TenantFilter 'contoso.com' -PageSize 100 } | Should -Throw '*ync*first*'
    }
}
