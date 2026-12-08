BeforeAll {
    $script:RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    function New-CIPPDbRequest { param($TenantFilter, $Type, $Fields) }
    . (Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public/PrepareHooks/Get-CIPPBaselineEnableLitigationHoldState.ps1')

    $script:Mailboxes = @(
        [PSCustomObject]@{ UPN = 'none@contoso.com'; LicensedForLitigationHold = $true; LitigationHoldEnabled = $false; LitigationHoldDuration = 'Unlimited' }
        [PSCustomObject]@{ UPN = 'short@contoso.com'; LicensedForLitigationHold = $true; LitigationHoldEnabled = $true; LitigationHoldDuration = '30.00:00:00' }
        [PSCustomObject]@{ UPN = 'equal@contoso.com'; LicensedForLitigationHold = $true; LitigationHoldEnabled = $true; LitigationHoldDuration = '3650.00:00:00' }
        [PSCustomObject]@{ UPN = 'long@contoso.com'; LicensedForLitigationHold = $true; LitigationHoldEnabled = $true; LitigationHoldDuration = '7300.00:00:00' }
        [PSCustomObject]@{ UPN = 'forever@contoso.com'; LicensedForLitigationHold = $true; LitigationHoldEnabled = $true; LitigationHoldDuration = 'Unlimited' }
        [PSCustomObject]@{ UPN = 'unknown-status@contoso.com'; LicensedForLitigationHold = $true; LitigationHoldEnabled = $null; LitigationHoldDuration = '7300.00:00:00' }
        [PSCustomObject]@{ UPN = 'unknown-duration@contoso.com'; LicensedForLitigationHold = $true; LitigationHoldEnabled = $true; LitigationHoldDuration = $null }
        [PSCustomObject]@{ UPN = 'garbled-duration@contoso.com'; LicensedForLitigationHold = $true; LitigationHoldEnabled = $true; LitigationHoldDuration = 'soon' }
        [PSCustomObject]@{ UPN = 'unlicensed@contoso.com'; LicensedForLitigationHold = $false; LitigationHoldEnabled = $true; LitigationHoldDuration = '30.00:00:00' }
    )
    function Invoke-Hook {
        param($Days)
        (Get-CIPPBaselineEnableLitigationHoldState -Item ([PSCustomObject]@{ Variables = [PSCustomObject]@{ days = $Days } }) -TenantFilter 'contoso.onmicrosoft.com').Current.offenders
    }
}

Describe 'Get-CIPPBaselineEnableLitigationHoldState' {
    BeforeEach {
        Mock New-CIPPDbRequest { $script:Mailboxes }
    }

    It 'keeps the previous hold-only verdict when no days are set' {
        @(Invoke-Hook '') | Should -Be @('none@contoso.com', 'unknown-status@contoso.com')
    }

    It 'flags a hold shorter than the set days and never a longer one' {
        @(Invoke-Hook '3650') | Should -Contain 'short@contoso.com'
        @(Invoke-Hook '3650') | Should -Not -Contain 'long@contoso.com'
    }

    It 'flags every limited hold when the days are Unlimited' {
        @(Invoke-Hook 'Unlimited') | Should -Be @('equal@contoso.com', 'garbled-duration@contoso.com', 'long@contoso.com', 'none@contoso.com', 'short@contoso.com', 'unknown-duration@contoso.com', 'unknown-status@contoso.com')
    }

    It 'flags a mailbox whose hold status or duration cannot be read when days are set' {
        @(Invoke-Hook '3650') | Should -Be @('garbled-duration@contoso.com', 'none@contoso.com', 'short@contoso.com', 'unknown-duration@contoso.com', 'unknown-status@contoso.com')
    }
}

Describe 'EnableLitigationHold remediation' {
    BeforeAll {
        function Write-LogMessage { param($API, $tenant, $message, $Sev, $LogData) }
        function Set-CippBaselineRunContext { param($RunId) }
        function Update-CippQueueEntry { param($RowKey, $Status, $Name) }
        function Get-CippTable { param($tablename) @{} }
        function ConvertTo-CIPPODataFilterValue { param($Value, $Type) "$Value" }
        function Get-CIPPAzDataTableEntity { param($Filter) }
        function Remove-CIPPAzDataTableEntity { param($Entity, [switch]$Force) }
        function Add-CIPPBaselineHistoryEvent { param($TenantFilter, $Standard, $Mode, $TriggeredBy, $Outcome, $Detail, $RunId, $Remediated) }
        function Set-CIPPBaselineResult { param($Result, $Prior, $RunId, $Detail) }
        function Send-CIPPBaselineAlert { param($Result) }
        function Get-CippException { param($Exception) }
        function Get-CIPPTextReplacement { param($TenantFilter, $Text, [switch]$EscapeForJson) $Text }
        function Get-CIPPTenantCapabilities { param($TenantFilter) }
        function Get-CIPPBaselineDefinition { param($Name) }
        function Wait-CIPPBaselineCacheReady { param($TenantFilter, $Definition, $RunId) $false }
        function Set-CIPPDBCacheMailboxes { param($TenantFilter, $Types) }
        function New-ExoRequest { param($tenantid, $cmdlet, $cmdParams, $Select, [switch]$StreamPages) }
        function New-ExoBulkRequest { param($tenantid, $cmdletArray, $useSystemMailbox, $Select, [int]$MaxConcurrency = 1, [switch]$Compliance) }

        $Public = Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public'
        . (Join-Path $script:RepoRoot 'Modules/CIPPCore/Public/Get-CIPPIntuneCompareExclusions.ps1')
        . (Join-Path $script:RepoRoot 'Modules/CIPPCore/Public/Compare-CIPPIntuneObject.ps1')
        . (Join-Path $Public 'Helpers/Get-CIPPBaselineCommand.ps1')
        . (Join-Path $Public 'Helpers/Expand-CIPPBaselineToken.ps1')
        . (Join-Path $Public 'Helpers/Invoke-CIPPBaselineStandard.ps1')
        . (Join-Path $Public 'Executors/Invoke-CIPPBaselineExoBulkSweep.ps1')
        . (Join-Path $Public 'Executors/Invoke-CIPPBaselineEnableLitigationHold.ps1')

        $script:Definition = Get-Content (Join-Path $script:RepoRoot 'Config/BaselineStandards/Exchange Standards/EnableLitigationHold.json') -Raw | ConvertFrom-Json
        function Get-TestGuid { param($Upn) "$([guid]::new([Security.Cryptography.MD5]::HashData([Text.Encoding]::UTF8.GetBytes("$Upn"))))" }
        # Cached: @(UPN, enabled, duration). Live: UPN -> @(enabled, duration, live UPN if it differs).
        function Invoke-Run {
            param($Days, $Cached, $Live, [ValidateSet('rows', 'failed page')]$LiveShape = 'rows', [ValidateSet('all', 'none', 'first only')]$Replies = 'all', $WriteErrors = @(), $Mode = 'run', [switch]$Force)
            $script:CachedRows = @(foreach ($Row in $Cached) { [PSCustomObject]@{ UPN = $Row[0]; ExchangeGuid = Get-TestGuid $Row[0]; LicensedForLitigationHold = $true; LitigationHoldEnabled = $Row[1]; LitigationHoldDuration = $Row[2] } })
            $script:Live = $Live
            $script:LiveShape = $LiveShape
            $script:Replies = $Replies
            $script:WriteErrors = $WriteErrors
            $script:Writes = [System.Collections.Generic.List[object]]::new()
            Invoke-CIPPBaselineStandard -Mode $Mode -Force:$Force -Item @{
                TenantFilter = 'contoso.onmicrosoft.com'; Standard = 'EnableLitigationHold'; BaseName = 'EnableLitigationHold'
                Variables = [PSCustomObject]@{ days = $Days }; Tiers = @(); AlertEnabled = $false; RemediateEnabled = $true
            }
        }
    }

    BeforeEach {
        Mock Get-CIPPBaselineDefinition { $script:Definition }
        Mock Get-CIPPAzDataTableEntity { @() }
        Mock Set-CIPPBaselineResult { }
        Mock Add-CIPPBaselineHistoryEvent { }
        Mock Send-CIPPBaselineAlert { }
        Mock Write-LogMessage { }
        Mock Set-CIPPDBCacheMailboxes { }
        Mock Get-CIPPTenantCapabilities { [PSCustomObject]@{ EXCHANGE_S_ENTERPRISE = $true } }
        Mock New-CIPPDbRequest { $script:CachedRows }
        Mock New-ExoRequest {
            $Rows = @(foreach ($Upn in $script:Live.Keys) {
                    $State = $script:Live[$Upn]
                    [PSCustomObject]@{ ExchangeGuid = Get-TestGuid $Upn; UserPrincipalName = $State[2] ?? $Upn; LitigationHoldEnabled = $State[0]; LitigationHoldDuration = $State[1] }
                })
            [PSCustomObject]@{ Value = $Rows }
            if ($script:LiveShape -eq 'failed page') { throw 'Exchange returned HTTP 503 for the next page' }
            [PSCustomObject]@{ Value = @([PSCustomObject]@{ ExchangeGuid = Get-TestGuid 'other@contoso.com'; UserPrincipalName = 'other@contoso.com'; LitigationHoldEnabled = $false; LitigationHoldDuration = 'Unlimited' }) }
        }
        Mock New-ExoBulkRequest {
            $First = $true
            foreach ($Command in $cmdletArray) {
                $script:Writes.Add($Command.CmdletInput.Parameters)
                if ($script:Replies -eq 'none' -or ($script:Replies -eq 'first only' -and -not $First)) { continue }
                $First = $false
                if ($script:WriteErrors -contains $Command.OperationGuid) {
                    [PSCustomObject]@{ error = 'The operation could not be performed'; target = $null; OperationGuid = $Command.OperationGuid }
                } else {
                    [PSCustomObject]@{ Success = $true; OperationGuid = $Command.OperationGuid }
                }
            }
        }
    }

    It 'does not shorten a hold raised to 7300 days since the cache read 30, after one paged scan' {
        $Result = Invoke-Run -Days '3650' -Cached @(, @('a@contoso.com', $true, '30.00:00:00')) -Live @{ 'a@contoso.com' = @($true, '7300.00:00:00') }
        $script:Writes.Count | Should -Be 0
        $Result.Outcome | Should -Be 'Compliant'
        $Result.Remediated | Should -BeFalse
        Should -Invoke New-ExoRequest -Times 1 -Exactly -ParameterFilter {
            $cmdlet -eq 'Get-Mailbox' -and $cmdParams.ResultSize -eq 'Unlimited' -and $StreamPages.IsPresent -and $Select -eq 'ExchangeGuid,UserPrincipalName,LitigationHoldEnabled,LitigationHoldDuration'
        }
        Should -Invoke New-ExoBulkRequest -Times 0 -Exactly
    }

    It 'does not touch a hold switched on as Unlimited since the cache read it off, with days "<Days>"' -ForEach @(@{ Days = '3650' }, @{ Days = 'Unlimited' }) {
        $Result = Invoke-Run -Days $Days -Cached @(, @('a@contoso.com', $false, 'Unlimited')) -Live @{ 'a@contoso.com' = @($true, 'Unlimited') }
        $script:Writes.Count | Should -Be 0
        $Result.Outcome | Should -Be 'Compliant'
    }

    It 'writes the days set when the live hold is still 30 days' {
        $Result = Invoke-Run -Days '3650' -Cached @(, @('a@contoso.com', $true, '30.00:00:00')) -Live @{ 'a@contoso.com' = @($true, '30.00:00:00') }
        $script:Writes.Count | Should -Be 1
        $script:Writes[0].Identity | Should -Be 'a@contoso.com'
        $script:Writes[0].LitigationHoldEnabled | Should -BeTrue
        $script:Writes[0].LitigationHoldDuration | Should -Be '3650'
        $Result.Outcome | Should -Be 'Remediated'
        Should -Invoke New-ExoBulkRequest -Times 1 -Exactly -ParameterFilter { $cmdletArray[0].CmdletInput.CmdletName -eq 'Set-Mailbox' -and $cmdletArray[0].OperationGuid -eq 'a@contoso.com' }
        Should -Invoke Set-CIPPDBCacheMailboxes -Times 1 -Exactly -ParameterFilter { $Types -eq 'None' }
    }

    It 'writes nothing and reports an error when a scan page fails after the first' {
        $Result = Invoke-Run -Days '3650' -LiveShape 'failed page' -Cached @(@('a@contoso.com', $false, 'Unlimited'), @('b@contoso.com', $true, '30.00:00:00')) -Live @{ 'a@contoso.com' = @($false, 'Unlimited'); 'b@contoso.com' = @($true, '30.00:00:00') }
        $script:Writes.Count | Should -Be 0
        $Result.Outcome | Should -Be 'Error'
        Should -Invoke New-ExoBulkRequest -Times 0 -Exactly
        Should -Invoke Set-CIPPDBCacheMailboxes -Times 0 -Exactly
    }

    It 'writes nothing and reports an error when no target is in the scan' {
        $Result = Invoke-Run -Days '3650' -Cached @(@('a@contoso.com', $false, 'Unlimited'), @('b@contoso.com', $true, '30.00:00:00')) -Live @{}
        $script:Writes.Count | Should -Be 0
        $Result.Outcome | Should -Be 'Error'
    }

    It 'skips a target missing from the scan, writes the other and records Remediated with a warning' {
        $Result = Invoke-Run -Days '3650' -Cached @(@('a@contoso.com', $false, 'Unlimited'), @('b@contoso.com', $true, '30.00:00:00')) -Live @{ 'b@contoso.com' = @($true, '30.00:00:00') }
        @($script:Writes.Identity) | Should -Be @('b@contoso.com')
        $Result.Outcome | Should -Be 'Remediated'
        $Result.Status | Should -Be 'Compliant'
        $Result.PendingVerification | Should -BeTrue
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $Sev -eq 'Warning' -and $message -like '*1 mailboxes not changed, their live hold could not be read*: a@contoso.com' }
    }

    It 'logs a mailbox left alone at Info and does not write it' {
        $Result = Invoke-Run -Days '3650' -Cached @(@('a@contoso.com', $true, '30.00:00:00'), @('b@contoso.com', $true, '30.00:00:00')) -Live @{ 'a@contoso.com' = @($true, '7300.00:00:00'); 'b@contoso.com' = @($true, '30.00:00:00') }
        @($script:Writes.Identity) | Should -Be @('b@contoso.com')
        $Result.Outcome | Should -Be 'Remediated'
        Should -Invoke Write-LogMessage -Times 0 -Exactly -ParameterFilter { $Sev -eq 'Warning' }
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $Sev -eq 'Info' -and $message -like '*1 mailboxes left alone*: a@contoso.com (7300.00:00:00)' }
    }

    It 'logs each mailbox it is about to change with its hold before the change' {
        $null = Invoke-Run -Days '3650' -Cached @(@('a@contoso.com', $false, 'Unlimited'), @('b@contoso.com', $true, '30.00:00:00'), @('c@contoso.com', $true, '30.00:00:00')) -Live @{ 'a@contoso.com' = @($false, 'Unlimited'); 'b@contoso.com' = @($true, '30.00:00:00'); 'c@contoso.com' = @($true, '7300.00:00:00') }
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter {
            $Sev -eq 'Info' -and $message -eq 'EnableLitigationHold: changing 2 mailboxes, hold before the change: a@contoso.com (no hold), b@contoso.com (30.00:00:00)' -and
            (@($LogData) -join '|') -eq 'a@contoso.com (no hold)|b@contoso.com (30.00:00:00)'
        }
    }

    It 'names the first 100 mailboxes in the change line and keeps all of them in its log data' {
        $Cached = @(foreach ($i in 1..101) { , @("u$i@contoso.com", $true, '30.00:00:00') })
        $Live = @{}; foreach ($i in 1..101) { $Live["u$i@contoso.com"] = @($true, '30.00:00:00') }
        $null = Invoke-Run -Days '3650' -Cached $Cached -Live $Live
        $script:Writes.Count | Should -Be 101
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter {
            $message -like 'EnableLitigationHold: changing 101 mailboxes*u100@contoso.com (30.00:00:00) and 1 more (all in this entry''s log data)' -and
            $message -notlike '*u101@*' -and @($LogData).Count -eq 101 -and @($LogData)[100] -eq 'u101@contoso.com (30.00:00:00)'
        }
    }

    It 'records an error when one mailbox could not be read and the other is left alone' {
        $Result = Invoke-Run -Days '3650' -Cached @(@('a@contoso.com', $false, 'Unlimited'), @('b@contoso.com', $true, '30.00:00:00')) -Live @{ 'b@contoso.com' = @($true, '7300.00:00:00') }
        $script:Writes.Count | Should -Be 0
        $Result.Outcome | Should -Be 'Error'
        $Result.Remediated | Should -BeFalse
        Should -Invoke New-ExoBulkRequest -Times 0 -Exactly
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $Sev -eq 'Warning' -and $message -like '*1 mailboxes not changed*a@contoso.com' }
    }

    It 'with no days set writes what dev writes to a mailbox still off, and leaves one switched on since the cache read' {
        $Result = Invoke-Run -Days '' -Cached @(@('off@contoso.com', $false, 'Unlimited'), @('now-on@contoso.com', $false, 'Unlimited')) -Live @{ 'off@contoso.com' = @($false, 'Unlimited'); 'now-on@contoso.com' = @($true, '30.00:00:00') }
        $script:Writes.Count | Should -Be 1
        ($script:Writes[0].Keys | Sort-Object) -join ',' | Should -Be 'Identity,LitigationHoldEnabled'
        $script:Writes[0].Identity | Should -Be 'off@contoso.com'
        $script:Writes[0].LitigationHoldEnabled | Should -BeTrue
        $Result.Outcome | Should -Be 'Remediated'
    }

    It 'never writes when the scanned mailbox with that ExchangeGuid has a different UPN' {
        $Result = Invoke-Run -Days '3650' -Cached @(, @('old@contoso.com', $true, '30.00:00:00')) -Live @{ 'old@contoso.com' = @($false, 'Unlimited', 'other@contoso.com') }
        $script:Writes.Count | Should -Be 0
        $Result.Outcome | Should -Be 'Error'
    }

    It 'reports an error when a live hold is on but its duration "<Duration>" cannot be read' -ForEach @(@{ Duration = $null }, @{ Duration = 'unknown' }) {
        $Result = Invoke-Run -Days '3650' -Cached @(, @('a@contoso.com', $true, '30.00:00:00')) -Live @{ 'a@contoso.com' = @($true, $Duration) }
        $script:Writes.Count | Should -Be 0
        $Result.Outcome | Should -Be 'Error'
    }

    It 'reports an error and sends no writes when the cached and live hold status is missing' {
        $Result = Invoke-Run -Days '3650' -Cached @(, @('a@contoso.com', $null, 'Unlimited')) -Live @{ 'a@contoso.com' = @($null, 'Unlimited') }
        $Result.Outcome | Should -Be 'Error'
        Should -Invoke New-ExoBulkRequest -Times 0 -Exactly
    }

    It 'makes no live read when only reporting' {
        $Result = Invoke-Run -Days '3650' -Mode 'compare' -Cached @(, @('a@contoso.com', $true, '30.00:00:00')) -Live @{ 'a@contoso.com' = @($true, '30.00:00:00') }
        $Result.Compliant | Should -BeFalse
        Should -Invoke New-ExoRequest -Times 0 -Exactly
        Should -Invoke New-ExoBulkRequest -Times 0 -Exactly
    }

    It 'does not record a remediation when a forced run has no targets' {
        $Result = Invoke-Run -Days '3650' -Mode 'oneoff' -Force -Cached @(, @('a@contoso.com', $true, '7300.00:00:00')) -Live @{}
        $Result.Outcome | Should -Be 'Compliant'
        $Result.Remediated | Should -BeFalse
        Should -Invoke New-ExoRequest -Times 0 -Exactly
    }
}
