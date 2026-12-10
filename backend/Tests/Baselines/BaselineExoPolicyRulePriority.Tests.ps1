# The anti-spam and anti-phishing standards can keep their rule above or below the tenant's other rules, or leave its
# priority alone. A baseline saved before the setting existed keeps grading and writing priority 0, and the other
# standards on the shared executor send exactly what they sent before.

BeforeAll {
    $script:RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $Baselines = Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public'

    function Get-CIPPBaselineCacheRows { [CmdletBinding()] param($TenantFilter, $Type, $CollectorType, $CollectorArgs, $Fields) }
    function Get-CIPPDbItem { [CmdletBinding()] param($TenantFilter, $Type, [switch]$CountsOnly) }
    function Get-CIPPTenantCapabilities { param($TenantFilter) }
    function New-ExoRequest { param($tenantid, $cmdlet, $cmdParams, $UseSystemMailbox) }
    function Write-LogMessage { param($API, $tenant, $message, $Sev, $LogData) }
    function Get-CippTable { param($tablename) @{} }
    function ConvertTo-CIPPODataFilterValue { param($Value, $Type) "$Value" }
    function Get-CIPPAzDataTableEntity { param($Filter) }
    function Remove-CIPPAzDataTableEntity { param($Entity, [switch]$Force) }
    function Add-CIPPBaselineHistoryEvent { param($TenantFilter, $Standard, $Mode, $TriggeredBy, $Outcome, $Detail, $RunId, $Remediated) }
    function Set-CIPPBaselineResult { param($Result, $Prior, $RunId, $Detail) }
    function Send-CIPPBaselineAlert { param($Result) }
    function Get-CIPPTextReplacement { param($TenantFilter, $Text, [switch]$EscapeForJson) }
    function Get-CIPPBaselineDefinition { param($Name) }
    function Wait-CIPPBaselineCacheReady { param($TenantFilter, $Definition, $RunId) $false }
    function Get-CippException { param($Exception) }

    foreach ($Name in @('SpamFilter', 'AntiPhish', 'MalwareFilter', 'SafeAttachment', 'SafeLinks')) {
        . (Join-Path $Baselines "PrepareHooks/Get-CIPPBaseline${Name}PolicyState.ps1")
    }
    . (Join-Path $Baselines 'Executors/Invoke-CIPPBaselineExoPolicyRule.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPCore/Public/Get-CIPPIntuneCompareExclusions.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPCore/Public/Compare-CIPPIntuneObject.ps1')
    . (Join-Path $Baselines 'Helpers/Get-CIPPBaselineCommand.ps1')
    . (Join-Path $Baselines 'Helpers/Expand-CIPPBaselineToken.ps1')
    . (Join-Path $Baselines 'Helpers/Invoke-CIPPBaselineStandard.ps1')

    $script:Families = @{
        SpamFilterPolicy     = @{ PolicyType = 'ExoHostedContentFilterPolicy'; RuleType = 'ExoHostedContentFilterRule'; Policy = 'Contoso Spam'; Rule = 'Contoso Spam'; Link = 'HostedContentFilterPolicy'; RuleCmdlet = 'HostedContentFilterRule' }
        AntiPhishPolicy      = @{ PolicyType = 'ExoAntiPhishPolicies'; RuleType = 'ExoAntiPhishRules'; Policy = 'Contoso Phish'; Rule = 'Contoso Phish Rule'; Link = 'AntiPhishPolicy'; RuleCmdlet = 'AntiPhishRule' }
        MalwareFilterPolicy  = @{ PolicyType = 'ExoMalwareFilterPolicies'; RuleType = 'ExoMalwareFilterRules'; Policy = 'Contoso Malware'; Rule = 'Contoso Malware Rule'; Link = 'MalwareFilterPolicy'; RuleCmdlet = 'MalwareFilterRule' }
        SafeAttachmentPolicy = @{ PolicyType = 'ExoSafeAttachmentPolicies'; RuleType = 'ExoSafeAttachmentRules'; Policy = 'Contoso Attachments'; Rule = 'Contoso Attachments Rule'; Link = 'SafeAttachmentPolicy'; RuleCmdlet = 'SafeAttachmentRule' }
        SafeLinksPolicy      = @{ PolicyType = 'ExoSafeLinksPolicies'; RuleType = 'ExoSafeLinksRules'; Policy = 'Contoso Links'; Rule = 'Contoso Links_Rule'; Link = 'SafeLinksPolicy'; RuleCmdlet = 'SafeLinksRule' }
    }

    function Use-Tenant {
        param($Standard, [string[]]$Order, [string]$State = 'Enabled', [string[]]$SentTo = @(), [string[]]$SentToMemberOf = @())
        $Family = $script:Families[$Standard]
        $script:Cache[$Family.PolicyType] = @([PSCustomObject]@{ Name = $Family.Policy; IsDefault = $false })
        $script:Cache[$Family.RuleType] = @(
            for ($I = 0; $I -lt $Order.Count; $I++) {
                $Name = if ($Order[$I] -eq 'CIPP') { $Family.Rule } else { $Order[$I] }
                $Policy = if ($Order[$I] -eq 'CIPP') { $Family.Policy } else { "$Name policy" }
                [PSCustomObject]@{ Name = $Name; Identity = $Name; $Family.Link = $Policy; State = $(if ($Order[$I] -eq 'CIPP') { $State } else { 'Enabled' }); Priority = $I; RecipientDomainIs = @('contoso.com'); SentTo = $(if ($Order[$I] -eq 'CIPP') { $SentTo }); SentToMemberOf = $(if ($Order[$I] -eq 'CIPP') { $SentToMemberOf }) }
            }
        )
    }

    function Invoke-Standard {
        param($Standard, $Variables = @{}, $Mode = 'run')
        $script:Definition = Get-Content -Raw -Path (Join-Path $script:RepoRoot "Config/BaselineStandards/Defender Standards/$Standard.json") | ConvertFrom-Json
        $Saved = @{ name = $script:Families[$Standard].Policy }
        foreach ($Key in $Variables.Keys) { $Saved[$Key] = $Variables[$Key] }
        $Item = @{ TenantFilter = 'contoso.com'; Standard = $Standard; BaseName = $Standard; Variables = [PSCustomObject]$Saved; Tiers = @(); RemediateEnabled = $true }
        Invoke-CIPPBaselineStandard -Item $Item -Mode $Mode
    }

    function Get-RuleCall {
        param($Standard)
        $script:Calls.Where({ $_.Cmdlet -match "^(New|Set)-$($script:Families[$Standard].RuleCmdlet)$" })
    }

    # Microsoft's renumbering for Set-*Rule -Priority: the rule takes the slot and the rules between move up or down one.
    function Use-CachedPriority {
        param($Standard, $Priority)
        $Family = $script:Families[$Standard]
        $Rows = [System.Collections.Generic.List[object]]::new()
        foreach ($Row in ($script:Cache[$Family.RuleType] | Sort-Object Priority)) { if ($Row.Name -ne $Family.Rule) { $Rows.Add($Row) } }
        $Rows.Insert($Priority, $script:Cache[$Family.RuleType].Where({ $_.Name -eq $Family.Rule })[0])
        for ($I = 0; $I -lt $Rows.Count; $I++) { $Rows[$I].Priority = $I }
    }
}

Describe 'Rule priority on the ExoPolicyRule standards' {
    BeforeEach {
        $script:Cache = @{ ExoAcceptedDomains = @([PSCustomObject]@{ Name = 'contoso.com'; DomainName = 'contoso.com' }) }
        Mock Get-CIPPBaselineCacheRows { $script:Cache[$Type] }
        Mock Get-CIPPTenantCapabilities { [PSCustomObject]@{ EXCHANGE_S_ENTERPRISE = $true; ATP_ENTERPRISE = $true } }
        Mock Get-CIPPBaselineDefinition { $script:Definition }
        Mock Get-CIPPTextReplacement { $Text }
        Mock Set-CIPPBaselineResult {}
        Mock Write-LogMessage {}
        $script:Calls = [System.Collections.Generic.List[object]]::new()
        Mock New-ExoRequest { $script:Calls.Add([PSCustomObject]@{ Cmdlet = $cmdlet; Params = $cmdParams }) }
    }

    Context 'a baseline saved before the setting existed' {
        It '<Standard> grades and writes priority 0 when the rule sits below client rules' -ForEach @(
            @{ Standard = 'SpamFilterPolicy' }
            @{ Standard = 'AntiPhishPolicy' }
        ) {
            Use-Tenant $Standard @('Client A', 'Client B', 'CIPP')
            $Result = Invoke-Standard $Standard -Mode 'compare'

            $Result.Item.Variables.RulePriority | Should -BeExactly 'Highest'
            $Result.ExpectedValue.rule.priority | Should -Be 0
            $Result.CurrentValue.rule.priority | Should -Be 2
            $Result.Diff.Property | Should -Contain 'rule.priority'
            $null = Invoke-Standard $Standard
            $Call = Get-RuleCall $Standard
            $Call.Cmdlet | Should -BeExactly "Set-$($script:Families[$Standard].RuleCmdlet)"
            $Call.Params.Priority | Should -Be 0
            $Call.Params.Identity | Should -BeExactly $script:Families[$Standard].Rule
        }

        It '<Standard> creates a missing rule at priority 0' -ForEach @(
            @{ Standard = 'SpamFilterPolicy' }
            @{ Standard = 'AntiPhishPolicy' }
        ) {
            Use-Tenant $Standard @('Client A', 'Client B')
            $Result = Invoke-Standard $Standard

            $Result.ExpectedValue.rule.priority | Should -Be 0
            $Call = Get-RuleCall $Standard
            $Call.Cmdlet | Should -BeExactly "New-$($script:Families[$Standard].RuleCmdlet)"
            $Call.Params.Priority | Should -Be 0
        }

        It '<Standard> reports no priority drift for a rule already at the top' -ForEach @(
            @{ Standard = 'SpamFilterPolicy' }
            @{ Standard = 'AntiPhishPolicy' }
        ) {
            Use-Tenant $Standard @('CIPP', 'Client A')
            $Result = Invoke-Standard $Standard -Mode 'compare'

            $Result.Diff.Property | Should -Not -Contain 'rule.priority'
            $script:Calls.Count | Should -Be 0
        }
    }

    Context 'Lowest' {
        It '<Standard> grades the rule against the highest cached priority and moves it there' -ForEach @(
            @{ Standard = 'SpamFilterPolicy' }
            @{ Standard = 'AntiPhishPolicy' }
        ) {
            Use-Tenant $Standard @('Client A', 'CIPP', 'Client B')
            $Result = Invoke-Standard $Standard @{ RulePriority = 'Lowest' } -Mode 'compare'

            $Result.ExpectedValue.rule.priority | Should -Be 2
            $Result.CurrentValue.rule.priority | Should -Be 1
            $Result.Diff.Property | Should -Contain 'rule.priority'
            $null = Invoke-Standard $Standard @{ RulePriority = 'Lowest' }
            (Get-RuleCall $Standard).Params.Priority | Should -Be 2
        }

        It '<Standard> is compliant after the move, with no further write of the priority' -ForEach @(
            @{ Standard = 'SpamFilterPolicy' }
            @{ Standard = 'AntiPhishPolicy' }
        ) {
            Use-Tenant $Standard @('CIPP', 'Client A', 'Client B')
            $null = Invoke-Standard $Standard @{ RulePriority = 'Lowest' }
            Use-CachedPriority $Standard (Get-RuleCall $Standard).Params.Priority
            $script:Calls.Clear()

            $Result = Invoke-Standard $Standard @{ RulePriority = 'Lowest' } -Mode 'compare'
            $Result.ExpectedValue.rule.priority | Should -Be 2
            $Result.CurrentValue.rule.priority | Should -Be 2
            $Result.Diff.Property | Should -Not -Contain 'rule.priority'
        }

        It '<Standard> keeps a rule that is already last where it is' -ForEach @(
            @{ Standard = 'SpamFilterPolicy'; Order = @('Client A', 'Client B', 'CIPP'); Last = 2 }
            @{ Standard = 'AntiPhishPolicy'; Order = @('Client A', 'Client B', 'CIPP'); Last = 2 }
            @{ Standard = 'SpamFilterPolicy'; Order = @('CIPP'); Last = 0 }
            @{ Standard = 'AntiPhishPolicy'; Order = @('CIPP'); Last = 0 }
        ) {
            Use-Tenant $Standard $Order
            $Result = Invoke-Standard $Standard @{ RulePriority = 'Lowest' } -Mode 'compare'

            $Result.ExpectedValue.rule.priority | Should -Be $Last
            $Result.CurrentValue.rule.priority | Should -Be $Last
            $Result.Diff.Property | Should -Not -Contain 'rule.priority'
            $null = Invoke-Standard $Standard @{ RulePriority = 'Lowest' }
            (Get-RuleCall $Standard).Params.Priority | Should -Be $Last
        }

        It '<Standard> reports drift when a client rule is added below it' -ForEach @(
            @{ Standard = 'SpamFilterPolicy' }
            @{ Standard = 'AntiPhishPolicy' }
        ) {
            Use-Tenant $Standard @('Client A', 'CIPP', 'Client B')
            $Result = Invoke-Standard $Standard @{ RulePriority = 'Lowest' } -Mode 'compare'

            $Result.Diff.Property | Should -Contain 'rule.priority'
        }

        It '<Standard> creates a missing rule without a priority, so it is added at the bottom' -ForEach @(
            @{ Standard = 'SpamFilterPolicy' }
            @{ Standard = 'AntiPhishPolicy' }
        ) {
            Use-Tenant $Standard @('Client A', 'Client B')
            $Result = Invoke-Standard $Standard @{ RulePriority = 'Lowest' }

            $Result.ExpectedValue.rule.priority | Should -Be 2
            $Call = Get-RuleCall $Standard
            $Call.Cmdlet | Should -BeExactly "New-$($script:Families[$Standard].RuleCmdlet)"
            $Call.Params.Keys | Should -Not -Contain 'Priority'
        }

        It '<Standard> moves and then enables a disabled rule' -ForEach @(
            @{ Standard = 'SpamFilterPolicy' }
            @{ Standard = 'AntiPhishPolicy' }
        ) {
            Use-Tenant $Standard @('CIPP', 'Client A') -State 'Disabled'
            $null = Invoke-Standard $Standard @{ RulePriority = 'Lowest' }

            $Cmdlet = $script:Families[$Standard].RuleCmdlet
            $script:Calls.Cmdlet | Should -BeExactly @($script:Calls[0].Cmdlet, "Set-$Cmdlet", "Enable-$Cmdlet")
            $script:Calls[1].Params.Priority | Should -Be 1
        }
    }

    Context 'Leave the priority as it is' {
        It '<Standard> neither grades nor writes the priority of an existing rule' -ForEach @(
            @{ Standard = 'SpamFilterPolicy' }
            @{ Standard = 'AntiPhishPolicy' }
        ) {
            Use-Tenant $Standard @('Client A', 'CIPP', 'Client B') -State 'Disabled'
            $Result = Invoke-Standard $Standard @{ RulePriority = 'Unmanaged' } -Mode 'compare'

            $Result.ExpectedValue.rule.PSObject.Properties.Name | Should -Not -Contain 'priority'
            $Result.CurrentValue.rule.PSObject.Properties.Name | Should -Not -Contain 'priority'
            $null = Invoke-Standard $Standard @{ RulePriority = 'Unmanaged' }
            $Cmdlet = $script:Families[$Standard].RuleCmdlet
            $script:Calls.Cmdlet | Should -BeExactly @($script:Calls[0].Cmdlet, "Set-$Cmdlet", "Enable-$Cmdlet")
            $script:Calls[1].Params.Keys | Should -Not -Contain 'Priority'
        }

        It '<Standard> creates a missing rule without a priority' -ForEach @(
            @{ Standard = 'SpamFilterPolicy' }
            @{ Standard = 'AntiPhishPolicy' }
        ) {
            Use-Tenant $Standard @('Client A')
            $null = Invoke-Standard $Standard @{ RulePriority = 'Unmanaged' }

            $Call = Get-RuleCall $Standard
            $Call.Cmdlet | Should -BeExactly "New-$($script:Families[$Standard].RuleCmdlet)"
            $Call.Params.Keys | Should -Not -Contain 'Priority'
        }
    }

    Context 'a rule that also has user or group inclusions' {
        It '<Standard> with <Name> sends the priority and the clear in one rule write' -ForEach @(
            foreach ($Standard in @('SpamFilterPolicy', 'AntiPhishPolicy')) {
                @{ Standard = $Standard; Variables = @{}; Name = 'a baseline without the setting'; Priority = 0 }
                @{ Standard = $Standard; Variables = @{ RulePriority = 'Lowest' }; Name = 'Lowest'; Priority = 2 }
                @{ Standard = $Standard; Variables = @{ RulePriority = 'Unmanaged' }; Name = 'Leave'; Priority = $null }
            }
        ) {
            Use-Tenant $Standard @('Client A', 'CIPP', 'Client B') -SentTo 'pilot@contoso.com' -SentToMemberOf 'Pilot Group'
            $null = Invoke-Standard $Standard $Variables

            $Call = Get-RuleCall $Standard
            @($Call).Count | Should -Be 1
            $Call.Cmdlet | Should -BeExactly "Set-$($script:Families[$Standard].RuleCmdlet)"
            $Call.Params.ContainsKey('SentTo') -and $null -eq $Call.Params.SentTo | Should -BeTrue
            $Call.Params.ContainsKey('SentToMemberOf') -and $null -eq $Call.Params.SentToMemberOf | Should -BeTrue
            if ($null -eq $Priority) {
                $Call.Params.Keys | Should -Not -Contain 'Priority'
            } else {
                $Call.Params.Priority | Should -Be $Priority
            }
        }

        It '<Standard> with <Name> sends no inclusion parameter when the rule has none' -ForEach @(
            foreach ($Standard in @('SpamFilterPolicy', 'AntiPhishPolicy')) {
                @{ Standard = $Standard; Variables = @{}; Name = 'a baseline without the setting'; Priority = 0 }
                @{ Standard = $Standard; Variables = @{ RulePriority = 'Lowest' }; Name = 'Lowest'; Priority = 2 }
                @{ Standard = $Standard; Variables = @{ RulePriority = 'Unmanaged' }; Name = 'Leave'; Priority = $null }
            }
        ) {
            Use-Tenant $Standard @('Client A', 'CIPP', 'Client B')
            $null = Invoke-Standard $Standard $Variables

            $Call = Get-RuleCall $Standard
            $Call.Params.Keys | Should -Not -Contain 'SentTo'
            $Call.Params.Keys | Should -Not -Contain 'SentToMemberOf'
            Should -Invoke Write-LogMessage -Times 0 -Exactly -ParameterFilter { $message -like '*inclusions*' }
        }

        It '<Standard> with Leave reports and clears the inclusion without grading the priority' -ForEach @(
            @{ Standard = 'SpamFilterPolicy' }
            @{ Standard = 'AntiPhishPolicy' }
        ) {
            Use-Tenant $Standard @('Client A', 'CIPP', 'Client B') -SentTo 'pilot@contoso.com'
            $Result = Invoke-Standard $Standard @{ RulePriority = 'Unmanaged' } -Mode 'compare'

            @($Result.Diff.Property.Where({ $_ -like 'rule.*' })) | Should -BeExactly @('rule.sentTo.0')
        }

        It '<Standard> with Lowest reports the priority and the inclusion as two separate differences' -ForEach @(
            @{ Standard = 'SpamFilterPolicy' }
            @{ Standard = 'AntiPhishPolicy' }
        ) {
            Use-Tenant $Standard @('Client A', 'CIPP', 'Client B') -SentToMemberOf 'Pilot Group'
            $Result = Invoke-Standard $Standard @{ RulePriority = 'Lowest' } -Mode 'compare'

            @($Result.Diff.Property.Where({ $_ -like 'rule.*' }) | Sort-Object) | Should -BeExactly @('rule.priority', 'rule.sentToMemberOf.0')
        }
    }

    Context 'stored values' {
        It '<Standard> reads <Shape> as <Value>' -ForEach @(
            foreach ($Standard in @('SpamFilterPolicy', 'AntiPhishPolicy')) {
                @{ Standard = $Standard; Shape = 'a plain value'; Value = 'Lowest'; Stored = 'Lowest'; Priority = 2 }
                @{ Standard = $Standard; Shape = 'an option object'; Value = 'Lowest'; Stored = [PSCustomObject]@{ label = 'Lowest (below all other custom rules)'; value = 'Lowest' }; Priority = 2 }
                @{ Standard = $Standard; Shape = 'an option object'; Value = 'Unmanaged'; Stored = [PSCustomObject]@{ label = 'Leave the priority as it is'; value = 'Unmanaged' }; Priority = $null }
                @{ Standard = $Standard; Shape = 'an unknown value'; Value = 'Highest'; Stored = 'Sideways'; Priority = 0 }
            }
        ) {
            Use-Tenant $Standard @('Client A', 'CIPP', 'Client B')
            $Result = Invoke-Standard $Standard @{ RulePriority = $Stored } -Mode 'compare'

            if ($null -eq $Priority) {
                $Result.ExpectedValue.rule.PSObject.Properties.Name | Should -Not -Contain 'priority'
            } else {
                $Result.ExpectedValue.rule.priority | Should -Be $Priority
            }
            $null = Invoke-Standard $Standard @{ RulePriority = $Stored }
            (Get-RuleCall $Standard).Params.Priority | Should -Be $Priority
        }
    }

    Context 'the built-in default anti-spam policy' {
        It 'grades and writes no rule with <RulePriority>' -ForEach @(
            @{ RulePriority = 'Highest' }
            @{ RulePriority = 'Lowest' }
            @{ RulePriority = 'Unmanaged' }
        ) {
            $script:Cache['ExoHostedContentFilterPolicy'] = @([PSCustomObject]@{ Name = 'Default'; IsDefault = $true })
            $script:Cache['ExoHostedContentFilterRule'] = @([PSCustomObject]@{ Name = 'Client A'; HostedContentFilterPolicy = 'Client A policy'; State = 'Enabled'; Priority = 0 })
            $Result = Invoke-Standard 'SpamFilterPolicy' @{ name = 'Default'; RulePriority = $RulePriority }

            $Result.ExpectedValue.PSObject.Properties.Name | Should -Not -Contain 'rule'
            @($Result.Diff.Property).Where({ $_ -like 'rule*' }) | Should -BeNullOrEmpty
            $script:Calls.Cmdlet | Should -BeExactly @('Set-HostedContentFilterPolicy')
        }
    }

    Context 'the other standards on the shared executor' {
        It '<Standard> still sends priority 0 when <Case>' -ForEach @(
            foreach ($Standard in @('MalwareFilterPolicy', 'SafeAttachmentPolicy', 'SafeLinksPolicy')) {
                @{ Standard = $Standard; Case = 'updating a rule'; Order = @('Client A', 'CIPP'); Verb = 'Set' }
                @{ Standard = $Standard; Case = 'creating a rule'; Order = @('Client A'); Verb = 'New' }
            }
        ) {
            Use-Tenant $Standard $Order
            $Family = $script:Families[$Standard]
            $Result = Invoke-Standard $Standard

            $Result.ExpectedValue.rule.priority | Should -Be 0
            $Result.Item.Variables.PSObject.Properties.Name | Should -Not -Contain 'RulePriority'
            $Call = Get-RuleCall $Standard
            $Call.Cmdlet | Should -BeExactly "$Verb-$($Family.RuleCmdlet)"
            $Call.Params.Priority | Should -Be 0
            $Keys = if ($Verb -eq 'Set') { @('Identity', 'Priority', 'RecipientDomainIs') } else { @('Name', 'Priority', 'RecipientDomainIs', $Family.Link) }
            @($Call.Params.Keys | Sort-Object) | Should -BeExactly @($Keys | Sort-Object)
        }
    }
}
