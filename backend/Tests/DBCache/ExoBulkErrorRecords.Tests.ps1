# New-ExoBulkRequest answers a cmdlet that failed with an { error, target } record. The collectors
# must not store that record as data, or let it replace what an earlier run cached.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    . (Join-Path $RepoRoot 'Modules/CIPPDB/Public/DBCache/Set-CIPPDBCacheExoPhishSimConfig.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPDB/Public/DBCache/Set-CIPPDBCacheExoSecOpsConfig.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPActivityTriggers/Public/Entrypoints/Activity Triggers/Mailbox Permissions/Push-GetMailboxPermissionsBatch.ps1')

    function New-ExoBulkRequest { param($tenantid, $cmdletArray, $useSystemMailbox, $ReturnWithCommand, $Select, $MaxConcurrency) }
    function Add-CIPPDbItem { param($TenantFilter, $Type, $Data, [switch]$AddCount, [switch]$ClearOnEmpty) }
    function Write-LogMessage { param($API, $tenant, $message, $sev, $LogData) }

    $script:Failure = [pscustomobject]@{ error = 'Exchange batch request failed (HTTP 401)'; target = $null }
    $script:MailboxGone = [pscustomobject]@{ error = "The operation couldn't be performed because object 'b' couldn't be found."; target = 'b' }
}

Describe 'Advanced delivery config collectors' {
    BeforeEach {
        $script:Stored = @{}
        Mock Add-CIPPDbItem { $script:Stored[$Type] = @($Data) }
    }

    It '<Command> stores nothing when the read failed' -ForEach @(
        @{ Command = 'Set-CIPPDBCacheExoPhishSimConfig' }
        @{ Command = 'Set-CIPPDBCacheExoSecOpsConfig' }
    ) {
        Mock New-ExoBulkRequest { $Out = @{}; foreach ($Cmd in $cmdletArray) { $Out[$Cmd.CmdletInput.CmdletName] = @($script:Failure) }; $Out }
        & $Command -TenantFilter 'contoso.com'
        $script:Stored.Count | Should -Be 0
    }

    It 'still stores the types Exchange answered for, empty ones included' {
        Mock New-ExoBulkRequest { @{ 'Get-PhishSimOverridePolicy' = @([pscustomobject]@{ Name = 'PhishSimOverridePolicy' }); 'Get-TenantAllowBlockListItems' = @($script:Failure) } }
        Set-CIPPDBCacheExoPhishSimConfig -TenantFilter 'contoso.com'
        @($script:Stored.Keys | Sort-Object) | Should -Be @('ExoPhishSimOverridePolicy', 'ExoPhishSimOverrideRule')
        $script:Stored['ExoPhishSimOverridePolicy'].Name | Should -Be 'PhishSimOverridePolicy'
        $script:Stored['ExoPhishSimOverrideRule'].Count | Should -Be 0
    }
}

Describe 'Push-GetMailboxPermissionsBatch' {
    BeforeAll {
        $script:Item = [pscustomobject]@{ TenantFilter = 'contoso.com'; Mailboxes = @('a@contoso.com', 'b@contoso.com'); MailboxData = @(); BatchNumber = 1; TotalBatches = 1 }
    }

    It 'leaves error records out of the permission rows' {
        Mock New-ExoBulkRequest {
            @{
                'Get-MailboxPermission'   = @([pscustomobject]@{ Identity = 'a'; User = 'NT AUTHORITY\SELF'; AccessRights = @('FullAccess') }, $script:MailboxGone)
                'Get-RecipientPermission' = @($script:MailboxGone)
            }
        }
        $Result = Push-GetMailboxPermissionsBatch -Item $script:Item
        @($Result['Get-MailboxPermission']).Identity | Should -Be 'a'
        @($Result['Get-RecipientPermission']).Count | Should -Be 0
    }

    It 'fails the activity when Exchange refused one of its batches, so the cached rows stay' {
        Mock New-ExoBulkRequest { @{ 'Get-MailboxPermission' = @([pscustomobject]@{ Identity = 'a'; User = 'x'; AccessRights = @('FullAccess') }, $script:Failure); 'Get-RecipientPermission' = @($script:Failure) } }
        { Push-GetMailboxPermissionsBatch -Item $script:Item } | Should -Throw '*HTTP 401*'
    }

    It 'fails the activity when none of its mailboxes could be read, but not over a single one' {
        Mock New-ExoBulkRequest { @{ 'Get-MailboxPermission' = @($script:MailboxGone); 'Get-RecipientPermission' = @($script:MailboxGone) } }
        { Push-GetMailboxPermissionsBatch -Item $script:Item } | Should -Throw "*couldn't be found*"
        $Single = $script:Item | Select-Object *
        $Single.Mailboxes = @('b@contoso.com')
        { Push-GetMailboxPermissionsBatch -Item $Single } | Should -Not -Throw
    }
}
