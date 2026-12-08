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
        @(Invoke-Hook '3650') | Should -Be @('none@contoso.com', 'short@contoso.com')
    }

    It 'flags every limited hold when the days are Unlimited' {
        @(Invoke-Hook 'Unlimited') | Should -Be @('equal@contoso.com', 'long@contoso.com', 'none@contoso.com', 'short@contoso.com')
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
        function Get-CIPPTextReplacement { param($TenantFilter, $Text, [switch]$EscapeForJson) $Text }
        function Get-CIPPTenantCapabilities { param($TenantFilter) }
        function Get-CIPPBaselineDefinition { param($Name) }
        function Wait-CIPPBaselineCacheReady { param($TenantFilter, $Definition, $RunId) $false }
        function Set-CIPPDBCacheMailboxes { param($TenantFilter, $Types) }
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
        function Invoke-Run {
            param($Days, $Cached, $Live, [ValidateSet('rows', 'error rows', 'no rows')]$LiveShape = 'rows', $Mode = 'run')
            $script:CachedRows = @(foreach ($Row in $Cached) { [PSCustomObject]@{ UPN = $Row[0]; LicensedForLitigationHold = $true; LitigationHoldEnabled = $Row[1]; LitigationHoldDuration = $Row[2] } })
            $script:Live = $Live
            $script:LiveShape = $LiveShape
            $script:Writes = [System.Collections.Generic.List[object]]::new()
            Invoke-CIPPBaselineStandard -Mode $Mode -Item @{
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
        Mock New-ExoBulkRequest {
            if (@($cmdletArray)[0].CmdletInput.CmdletName -eq 'Get-Mailbox') {
                if ($script:LiveShape -eq 'no rows') { return }
                foreach ($Command in $cmdletArray) {
                    $Id = $Command.OperationGuid
                    if ($script:LiveShape -eq 'error rows') {
                        [PSCustomObject]@{ error = 'Exchange batch request failed (HTTP 503)'; target = $null; OperationGuid = $Id }
                    } elseif ($script:Live.ContainsKey($Id)) {
                        [PSCustomObject]@{ UserPrincipalName = $Id; LitigationHoldEnabled = $script:Live[$Id][0]; LitigationHoldDuration = $script:Live[$Id][1]; OperationGuid = $Id }
                    }
                }
            } else {
                foreach ($Command in $cmdletArray) {
                    $script:Writes.Add($Command.CmdletInput.Parameters)
                    [PSCustomObject]@{ Success = $true; OperationGuid = $Command.OperationGuid }
                }
            }
        }
    }

    It 'does not shorten a hold raised to 7300 days since the cache read 30' {
        $Result = Invoke-Run -Days '3650' -Cached @(, @('a@contoso.com', $true, '30.00:00:00')) -Live @{ 'a@contoso.com' = @($true, '7300.00:00:00') }
        $script:Writes.Count | Should -Be 0
        $Result.Outcome | Should -Be 'Compliant'
        Should -Invoke New-ExoBulkRequest -Times 1 -Exactly -ParameterFilter { $cmdletArray[0].CmdletInput.CmdletName -eq 'Get-Mailbox' -and $Select -like '*LitigationHoldDuration*' }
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
        Should -Invoke Set-CIPPDBCacheMailboxes -Times 1 -Exactly
    }

    It 'writes nothing and reports an error when the live read returns <LiveShape>' -ForEach @(@{ LiveShape = 'error rows' }, @{ LiveShape = 'no rows' }) {
        $Result = Invoke-Run -Days '3650' -LiveShape $LiveShape -Cached @(@('a@contoso.com', $false, 'Unlimited'), @('b@contoso.com', $true, '30.00:00:00')) -Live @{}
        $script:Writes.Count | Should -Be 0
        $Result.Outcome | Should -Be 'Error'
        Should -Invoke Set-CIPPDBCacheMailboxes -Times 0 -Exactly
    }

    It 'skips and reports a target whose live row is missing and writes the others' {
        $Result = Invoke-Run -Days '3650' -Cached @(@('a@contoso.com', $false, 'Unlimited'), @('b@contoso.com', $true, '30.00:00:00')) -Live @{ 'b@contoso.com' = @($true, '30.00:00:00') }
        @($script:Writes.Identity) | Should -Be @('b@contoso.com')
        $Result.Outcome | Should -Be 'Remediated'
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $Sev -eq 'Warning' -and $message -like '*1 of 2 mailboxes not written*a@contoso.com -> live hold not read*' }
    }

    It 'with no days set writes what dev writes to a mailbox still off, and leaves one switched on since the cache read' {
        $Result = Invoke-Run -Days '' -Cached @(@('off@contoso.com', $false, 'Unlimited'), @('now-on@contoso.com', $false, 'Unlimited')) -Live @{ 'off@contoso.com' = @($false, 'Unlimited'); 'now-on@contoso.com' = @($true, '30.00:00:00') }
        $script:Writes.Count | Should -Be 1
        ($script:Writes[0].Keys | Sort-Object) -join ',' | Should -Be 'Identity,LitigationHoldEnabled'
        $script:Writes[0].Identity | Should -Be 'off@contoso.com'
        $script:Writes[0].LitigationHoldEnabled | Should -BeTrue
        $Result.Outcome | Should -Be 'Remediated'
    }

    It 'makes no live read when only reporting' {
        $Result = Invoke-Run -Days '3650' -Mode 'compare' -Cached @(, @('a@contoso.com', $true, '30.00:00:00')) -Live @{ 'a@contoso.com' = @($true, '30.00:00:00') }
        $Result.Compliant | Should -BeFalse
        Should -Invoke New-ExoBulkRequest -Times 0 -Exactly
    }
}
