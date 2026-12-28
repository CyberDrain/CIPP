# PriorityAccountProtection and PriorityAccountGroup, run through the real engine, hook, executors and definitions.

BeforeAll {
    $script:RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    function Write-LogMessage { param($API, $tenant, $message, $Sev, $LogData) }
    function Set-CippBaselineRunContext { param($RunId) }
    function Get-CippTable { param($tablename) @{} }
    function ConvertTo-CIPPODataFilterValue { param($Value, $Type) "$Value" }
    function Get-CIPPAzDataTableEntity { param($Filter) }
    function Remove-CIPPAzDataTableEntity { param($Entity, [switch]$Force) }
    function Add-CIPPBaselineHistoryEvent { param($TenantFilter, $Standard, $Mode, $TriggeredBy, $Outcome, $Detail, $RunId, $Remediated) }
    function Set-CIPPBaselineResult { param($Result, $Prior, $RunId, $Detail) }
    function Send-CIPPBaselineAlert { param($Result) }
    function New-CIPPDbRequest { param($TenantFilter, $Type, $Fields, $Id) }
    function Get-CIPPDbItem { param($TenantFilter, $Type, [switch]$CountsOnly) }
    function Get-CIPPTextReplacement { param($TenantFilter, $Text, [switch]$EscapeForJson) $Text }
    function Get-CIPPTenantCapabilities { param($TenantFilter) }
    function Get-CIPPBaselineDefinition { param($Name) }
    function Get-CippException { param($Exception) }
    function New-ExoRequest { param($tenantid, $cmdlet, $cmdParams, $useSystemMailbox, [switch]$Compliance) }
    function New-ExoBulkRequest { param($tenantid, $cmdletArray, $useSystemMailbox, [switch]$Compliance, $MaxConcurrency) }
    function Set-CIPPDBCacheMailboxes { param($TenantFilter, $Types) }

    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Get-CIPPIntuneCompareExclusions.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Compare-CIPPIntuneObject.ps1')
    foreach ($Helper in 'Get-CIPPBaselineCommand', 'Expand-CIPPBaselineToken', 'Get-CIPPBaselineCacheRows', 'Test-CIPPBaselineCacheCollected', 'Invoke-CIPPBaselineStandard') {
        . (Join-Path $RepoRoot "Modules/CIPPBaselines/Public/Helpers/$Helper.ps1")
    }
    . (Join-Path $RepoRoot 'Modules/CIPPBaselines/Public/PrepareHooks/Get-CIPPBaselinePriorityAccountGroupState.ps1')
    foreach ($Executor in 'ExoRequest', 'ExoBulkSweep', 'PriorityAccountGroup') {
        . (Join-Path $RepoRoot "Modules/CIPPBaselines/Public/Executors/Invoke-CIPPBaseline$Executor.ps1")
    }

    $script:Definitions = @{}
    foreach ($Name in 'PriorityAccountProtection', 'PriorityAccountGroup') {
        $Definitions[$Name] = Get-Content (Join-Path $RepoRoot "Config/BaselineStandards/Defender Standards/$Name.json") -Raw | ConvertFrom-Json
    }

    $script:BusinessPremium = @{ ATP_ENTERPRISE = $true; EXCHANGE_S_ENTERPRISE = $true }
    $script:Plan2 = @{ THREAT_INTELLIGENCE = $true; EXCHANGE_S_ENTERPRISE = $true }

    function New-Mailbox {
        param($Id, [switch]$Vip)
        [PSCustomObject]@{ ExternalDirectoryObjectId = $Id; UPN = "$Id@contoso.com"; PersistedCapabilities = @('BPOS_S_Standard') + @(if ($Vip) { 'CapabilityVIP' }) }
    }
    function New-Member {
        param($Id, $Type = 'user')
        [PSCustomObject]@{ '@odata.type' = "#microsoft.graph.$Type"; id = $Id; displayName = $Id; userPrincipalName = if ($Type -eq 'user') { "$Id@contoso.com" } }
    }
    function Invoke-Standard {
        param($Name = 'PriorityAccountGroup', $Mode = 'compare')
        $Item = @{ TenantFilter = 'contoso.onmicrosoft.com'; Standard = $Name; BaseName = $Name; Variables = [PSCustomObject]@{ GroupName = 'Executives' }; Tiers = @(); AlertEnabled = $false; RemediateEnabled = $true }
        Invoke-CIPPBaselineStandard -Item $Item -Mode $Mode
    }
}

Describe 'Priority accounts baselines' {
    BeforeEach {
        $script:TenantPlans = $BusinessPremium
        $script:Groups = @([PSCustomObject]@{ id = 'g1'; displayName = 'Executives'; groupTypes = @() })
        $script:Members = @(New-Member 'ceo'; New-Member 'cfo')
        $script:Mailboxes = @(New-Mailbox 'ceo' -Vip; New-Mailbox 'cfo'; New-Mailbox 'clerk')
        $script:Settings = [PSCustomObject]@{ EnablePriorityAccountProtection = $true }
        $script:Writes = $null

        Mock Get-CIPPBaselineDefinition { $Definitions[$Name] }
        Mock Get-CIPPTenantCapabilities { [PSCustomObject]$TenantPlans }
        Mock Write-LogMessage {}
        Mock Set-CIPPDBCacheMailboxes {}
        Mock New-ExoRequest {}
        Mock New-ExoBulkRequest { $script:Writes = @($cmdletArray) }
        Mock Get-CIPPDbItem {}
        Mock New-CIPPDbRequest {
            switch ($Type) {
                'Mailboxes' { $Mailboxes }
                'ExoEmailTenantSettings' { $Settings }
                'Groups' { if ($Id) { [PSCustomObject]@{ members = $Members } } else { $Groups } }
            }
        }
    }

    Context 'licence tier' {
        It 'does not grade protection on Business Premium, and does grade the group' {
            (Invoke-Standard 'PriorityAccountProtection').Status | Should -Be 'Skipped - No License'
            (Invoke-Standard).Outcome | Should -Be 'Drift'
        }

        It 'turns protection back on with Plan 2' {
            $script:TenantPlans = $Plan2
            $script:Settings = [PSCustomObject]@{ EnablePriorityAccountProtection = $false }

            (Invoke-Standard 'PriorityAccountProtection' 'run').Outcome | Should -Be 'Remediated'

            Should -Invoke New-ExoRequest -Times 1 -Exactly -ParameterFilter { $cmdlet -eq 'Set-EmailTenantSettings' -and $cmdParams.EnablePriorityAccountProtection -eq $true }
        }
    }

    Context 'marking a group' {
        It 'marks only the unmarked direct members and never unmarks anyone' {
            $script:Mailboxes = @(New-Mailbox 'ceo' -Vip; New-Mailbox 'cfo'; New-Mailbox 'clerk' -Vip)

            (Invoke-Standard 'PriorityAccountGroup' 'run').Outcome | Should -Be 'Remediated'

            $Writes.CmdletInput.CmdletName | Should -Be 'Set-User'
            $Writes.CmdletInput.Parameters.Identity | Should -Be 'cfo@contoso.com'
            $Writes.CmdletInput.Parameters.VIP | Should -BeTrue
        }

        It 'is compliant with priority accounts outside the group, and lists them and what cannot be marked' {
            $script:Members = @(New-Member 'ceo'; New-Member 'guest'; New-Member 'Leads' 'group')
            $script:Mailboxes = @(New-Mailbox 'ceo' -Vip; New-Mailbox 'clerk' -Vip)

            $Result = Invoke-Standard

            $Result.Outcome | Should -Be 'Compliant'
            $Result.CurrentValue.otherPriorityAccounts | Should -Be 'clerk@contoso.com'
            $Result.CurrentValue.notIncluded | Should -Be @('guest@contoso.com (no mailbox)', 'Leads (nested group, its members are not included)')
        }

        It 'fills only the room left under 250 and reports the rest as an error' {
            $script:Members = @(New-Member 'cfo'; New-Member 'cto'; New-Member 'coo')
            $script:Mailboxes = @(foreach ($i in 1..249) { New-Mailbox "vip$i" -Vip }) + @(New-Mailbox 'cfo'; New-Mailbox 'cto'; New-Mailbox 'coo')

            $Result = Invoke-Standard 'PriorityAccountGroup' 'run'

            $Writes.CmdletInput.Parameters.Identity | Should -Be 'cfo@contoso.com'
            $Result.Outcome | Should -Be 'Error'
            Should -Invoke Write-LogMessage -ParameterFilter { $message -like '*not marked: coo@contoso.com, cto@contoso.com*' }
        }

        It 'writes nothing at 250 and does not claim the run remediated' {
            $script:Mailboxes = @(foreach ($i in 1..250) { New-Mailbox "vip$i" -Vip }) + @(New-Mailbox 'ceo'; New-Mailbox 'cfo')

            $Result = Invoke-Standard 'PriorityAccountGroup' 'run'

            $Result.Outcome | Should -Be 'Error'
            $Result.Remediated | Should -BeFalse
            Should -Invoke New-ExoBulkRequest -Times 0 -Exactly
        }

        It 'does not grade <Case>' -ForEach @(
            @{ Case = 'a missing group'; Groups = @(); Members = @(); Reason = "no group named 'Executives'*" }
            @{ Case = 'a name two groups share'; Groups = @([PSCustomObject]@{ id = 'g1'; displayName = 'Executives' }, [PSCustomObject]@{ id = 'g2'; displayName = 'executives' }); Members = @(); Reason = "2 groups are named*" }
            @{ Case = 'a dynamic group'; Groups = @([PSCustomObject]@{ id = 'g1'; displayName = 'Executives'; groupTypes = @('DynamicMembership') }); Members = $null; Reason = "'Executives' is a dynamic group*" }
            @{ Case = 'members that were never collected'; Groups = @([PSCustomObject]@{ id = 'g1'; displayName = 'Executives' }); Members = $null; Reason = "*have not been collected" }
        ) {
            $script:Groups = $Groups
            $script:Members = $Members
            Mock Get-CIPPDbItem { [PSCustomObject]@{ DataCount = 0 } }

            $Prepared = Get-CIPPBaselinePriorityAccountGroupState -Item @{ Variables = [PSCustomObject]@{ GroupName = 'Executives' } } -TenantFilter 'contoso.onmicrosoft.com'

            $Prepared.Current | Should -BeNullOrEmpty
            $Prepared.NoDataReason | Should -BeLike $Reason
        }

        It 'treats an empty group as nothing to mark' {
            $script:Members = @()

            (Invoke-Standard).Outcome | Should -Be 'Compliant'
        }
    }
}
