# Runs the REAL definition and prepare hook through the REAL engine and the REAL sweep executor.

BeforeAll {
    $script:RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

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
    function New-CIPPDbRequest { param($TenantFilter, $Type, $Fields) }
    function Get-CIPPTextReplacement { param($TenantFilter, $Text, [switch]$EscapeForJson) $Text }
    function Get-CIPPTenantCapabilities { param($TenantFilter) }
    function Get-CIPPBaselineDefinition { param($Name) }
    function Set-CIPPDBCacheExoHostedContentFilterPolicy { param($TenantFilter) }
    function New-ExoBulkRequest { param($tenantid, $cmdletArray, $useSystemMailbox, [switch]$Compliance, $MaxConcurrency) }

    . (Join-Path $script:RepoRoot 'Modules/CIPPCore/Public/Get-CIPPIntuneCompareExclusions.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPCore/Public/Compare-CIPPIntuneObject.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public/Helpers/Get-CIPPBaselineCommand.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public/Helpers/Expand-CIPPBaselineToken.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public/Helpers/Invoke-CIPPBaselineStandard.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public/Executors/Invoke-CIPPBaselineExoBulkSweep.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public/PrepareHooks/Get-CIPPBaselineSpamFilterAllowedDomainsState.ps1')

    $script:Definition = Get-Content (Join-Path $script:RepoRoot 'Config/BaselineStandards/Defender Standards/SpamFilterAllowedDomains.json') -Raw | ConvertFrom-Json

    function New-EngineItem {
        param($Senders)
        @{
            TenantFilter = 'contoso.onmicrosoft.com'; Standard = 'SpamFilterAllowedDomains'; BaseName = 'SpamFilterAllowedDomains'
            Variables = $(if ($null -eq $Senders) { [PSCustomObject]@{} } else { [PSCustomObject]@{ clearAllowedSenders = $Senders } }); Tiers = @(); AlertEnabled = $false; RemediateEnabled = $true
        }
    }
    # Shape verified live: Get-HostedContentFilterPolicy returns both lists as arrays, empty when unset.
    function New-Policy {
        param($Identity, $Senders = @(), $Domains = @())
        [PSCustomObject]@{ Identity = $Identity; AllowedSenders = @($Senders); AllowedSenderDomains = @($Domains); BlockedSenders = @('bad@x.test') } | ConvertTo-Json | ConvertFrom-Json
    }
    function Get-Writes {
        param($Calls)
        @(foreach ($Call in $Calls) {
                foreach ($Cmd in @($Call.cmdletArray)) { "$($Cmd.CmdletInput.Parameters.Identity):$(@($Cmd.CmdletInput.Parameters.Keys.Where({ $_ -ne 'Identity' }) | Sort-Object) -join '+')" }
            }) | Sort-Object
    }
}

Describe 'SpamFilterAllowedDomains' {
    BeforeEach {
        Mock Get-CIPPBaselineDefinition { $script:Definition }
        Mock Get-CIPPAzDataTableEntity { @() }
        Mock Set-CIPPBaselineResult { }
        Mock Add-CIPPBaselineHistoryEvent { }
        Mock Send-CIPPBaselineAlert { }
        Mock Write-LogMessage { }
        $script:Calls = [System.Collections.Generic.List[object]]::new()
        Mock New-ExoBulkRequest { $script:Calls.Add(@{ cmdletArray = $cmdletArray }) }
        Mock Set-CIPPDBCacheExoHostedContentFilterPolicy { }
        Mock Get-CIPPTenantCapabilities { [PSCustomObject]@{ EXCHANGE_S_ENTERPRISE = $true } }
        Mock New-CIPPDbRequest { @(
                New-Policy 'Default'
                New-Policy 'Domains' -Domains 'x.test', 'y.test'
                New-Policy 'Senders' -Senders 'a@x.test'
                New-Policy 'Both' -Senders 'a@x.test' -Domains 'x.test'
            ) }
    }

    It 'is compliant when no policy has an allowed domain, ignoring allowed senders by default' {
        Mock New-CIPPDbRequest { @(New-Policy 'Default'; New-Policy 'Senders' -Senders 'a@x.test') }
        (Invoke-CIPPBaselineStandard -Item (New-EngineItem) -Mode 'compare').Compliant | Should -BeTrue
        $null = Invoke-CIPPBaselineStandard -Item (New-EngineItem) -Mode 'run'
        Should -Invoke New-ExoBulkRequest -Times 0 -Exactly
    }

    It 'flags only policies with allowed domains by default' {
        $Result = Invoke-CIPPBaselineStandard -Item (New-EngineItem) -Mode 'compare'
        $Result.Compliant | Should -BeFalse
        $Result.CurrentValue.offenders | Should -Be @('Both', 'Domains')
    }

    It 'also flags policies with allowed senders when the switch is on' {
        $Result = Invoke-CIPPBaselineStandard -Item (New-EngineItem -Senders $true) -Mode 'compare'
        $Result.CurrentValue.offenders | Should -Be @('Both', 'Domains', 'Senders')
    }

    It 'clears only the domains list by default' {
        $Result = Invoke-CIPPBaselineStandard -Item (New-EngineItem) -Mode 'run'
        $Result.Remediated | Should -BeTrue
        Get-Writes $script:Calls | Should -Be @('Both:AllowedSenderDomains', 'Domains:AllowedSenderDomains')
    }

    It 'clears each list only where it has entries when the switch is on' {
        $null = Invoke-CIPPBaselineStandard -Item (New-EngineItem -Senders $true) -Mode 'run'
        Get-Writes $script:Calls | Should -Be @('Both:AllowedSenderDomains', 'Both:AllowedSenders', 'Domains:AllowedSenderDomains', 'Senders:AllowedSenders')
        $Clear = @($script:Calls[0].cmdletArray)[0].CmdletInput.Parameters.AllowedSenderDomains
        ConvertTo-Json $Clear -Compress | Should -Be '{"@odata.type":"#Exchange.GenericHashTable"}'
        ConvertTo-Json @($script:Calls[1].cmdletArray)[0].CmdletInput.Parameters.AllowedSenders -Compress | Should -Be '{"@odata.type":"#Exchange.GenericHashTable"}'
        @($script:Calls.cmdletArray.CmdletInput.CmdletName | Sort-Object -Unique) | Should -Be 'Set-HostedContentFilterPolicy'
        Should -Invoke Set-CIPPDBCacheExoHostedContentFilterPolicy -Times 1
    }

    It 'returns No Data, not compliant, on an empty cache' {
        Mock New-CIPPDbRequest { @() }
        $Result = Invoke-CIPPBaselineStandard -Item (New-EngineItem) -Mode 'compare'
        $Result.Compliant | Should -BeFalse
        $Result.Outcome | Should -Be 'Skipped-NoCache'
    }
}

Describe 'SpamFilterAllowedDomains with the Default Spam Filter Policy standard' {
    BeforeAll {
        function Get-TenantGroups { @() }
        function Get-Tenants { param($TenantFilter, [switch]$IncludeErrors) @([PSCustomObject]@{ customerId = 'cid-contoso'; defaultDomainName = 'contoso.com' }) }
        function Get-CIPPBaseline { $script:Baselines }
        function Expand-CIPPBaselineTemplatePackage { param($Definition, $Config, $TemplateRows) @() }
        . (Join-Path $script:RepoRoot 'Modules/CIPPCore/Public/Baselines/Get-CIPPBaselineWorkItems.ps1')
        . (Join-Path $script:RepoRoot 'Modules/CIPPCore/Public/Get-CIPPTenantLookup.ps1')

        $script:Definitions = @(
            $script:Definition
            Get-Content (Join-Path $script:RepoRoot 'Config/BaselineStandards/Defender Standards/SpamFilterPolicy.json') -Raw | ConvertFrom-Json
        )
        function Get-SpamWorkItems {
            param($AllowedSenderDomains)
            $Configs = @(
                [PSCustomObject]@{ standard = 'SpamFilterPolicy'; instance = 'SpamFilterPolicy'; variables = [PSCustomObject]@{ AllowedSenderDomains = $AllowedSenderDomains }; remediateEnabled = $true; alertEnabled = $false }
                [PSCustomObject]@{ standard = 'SpamFilterAllowedDomains'; instance = 'SpamFilterAllowedDomains'; variables = [PSCustomObject]@{}; remediateEnabled = $true; alertEnabled = $false }
            )
            $script:Baselines = @([PSCustomObject]@{
                    GUID = 'a'; templateName = 'Baseline a'; assignments = @([PSCustomObject]@{ value = 'contoso.com' }); assignedTenants = @('contoso.com'); excludedTenants = @()
                    disableScheduledRuns = $false; updatedAt = 100; stages = @([PSCustomObject]@{ name = 'Stage 1'; standardsConfig = $Configs })
                    tenantStates = @([PSCustomObject]@{ tenantFilter = 'contoso.com'; tenantName = 'Contoso'; currentStage = 1 })
                })
            @(Get-CIPPBaselineWorkItems)
        }
    }
    BeforeEach {
        Mock Get-CIPPBaselineDefinition { $script:Definitions }
        Mock Get-CIPPAzDataTableEntity { @() }
    }

    It 'parks both at Conflict when the policy standard sets allowed sender domains' {
        $Items = Get-SpamWorkItems @([PSCustomObject]@{ label = 'contoso.net'; value = 'contoso.net' })
        $Items.Count | Should -Be 2
        foreach ($Item in $Items) {
            $Item.Conflicted | Should -BeTrue
            $Item.RemediateEnabled | Should -BeFalse
        }
    }

    It 'runs both when the policy standard leaves allowed sender domains empty' {
        $Items = Get-SpamWorkItems $null
        $Items.Count | Should -Be 2
        foreach ($Item in $Items) {
            $Item.Conflicted | Should -Not -BeTrue
            $Item.RemediateEnabled | Should -BeTrue
        }
    }
}
