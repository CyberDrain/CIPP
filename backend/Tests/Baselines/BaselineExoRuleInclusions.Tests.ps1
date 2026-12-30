# A user or group inclusion on the rule ANDs with the domain list, so the policy only applies to those
# recipients while the baseline still graded the tenant compliant.

BeforeDiscovery {
    $script:Standards = @(
        @{ Standard = 'SpamFilterPolicy'; PolicyType = 'ExoHostedContentFilterPolicy'; RuleType = 'ExoHostedContentFilterRule'; Policy = 'Contoso Spam'; Rule = 'Contoso Spam'; Link = 'HostedContentFilterPolicy' }
        @{ Standard = 'AntiPhishPolicy'; PolicyType = 'ExoAntiPhishPolicies'; RuleType = 'ExoAntiPhishRules'; Policy = 'CIPP Default Anti-Phishing Policy'; Rule = 'CIPP Default Anti-Phishing Policy Rule'; Link = 'AntiPhishPolicy' }
        @{ Standard = 'MalwareFilterPolicy'; PolicyType = 'ExoMalwareFilterPolicies'; RuleType = 'ExoMalwareFilterRules'; Policy = 'CIPP Default Malware Policy'; Rule = 'CIPP Default Malware Policy Rule'; Link = 'MalwareFilterPolicy' }
        @{ Standard = 'SafeAttachmentPolicy'; PolicyType = 'ExoSafeAttachmentPolicies'; RuleType = 'ExoSafeAttachmentRules'; Policy = 'CIPP Default Safe Attachment Policy'; Rule = 'CIPP Default Safe Attachment Policy Rule'; Link = 'SafeAttachmentPolicy' }
        @{ Standard = 'SafeLinksPolicy'; PolicyType = 'ExoSafeLinksPolicies'; RuleType = 'ExoSafeLinksRules'; Policy = 'CIPP Default SafeLinks Policy'; Rule = 'CIPP Default SafeLinks Policy_Rule'; Link = 'SafeLinksPolicy' }
    )
}

BeforeAll {
    $script:RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $Baselines = Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public'

    function Get-CIPPBaselineCacheRows { [CmdletBinding()] param($TenantFilter, $Type, $CollectorType, $CollectorArgs, $Fields) }
    function Get-CIPPDbItem { [CmdletBinding()] param($TenantFilter, $Type, [switch]$CountsOnly) }
    function Get-CIPPTenantCapabilities { param($TenantFilter) }
    function New-ExoRequest { param($tenantid, $cmdlet, $cmdParams, $UseSystemMailbox) }
    function Write-LogMessage { param($API, $tenant, $message, $Sev, $LogData) }

    foreach ($Name in @('SpamFilter', 'AntiPhish', 'MalwareFilter', 'SafeAttachment', 'SafeLinks')) {
        . (Join-Path $Baselines "PrepareHooks/Get-CIPPBaseline${Name}PolicyState.ps1")
    }
    . (Join-Path $Baselines 'Executors/Invoke-CIPPBaselineExoPolicyRule.ps1')
    function Get-CIPPIntuneCompareExclusions { @() }
    . (Join-Path $script:RepoRoot 'Modules/CIPPCore/Public/Compare-CIPPIntuneObject.ps1')

    function Invoke-Remediation {
        param($Case, $SentTo, $SentToMemberOf)
        $script:Cache[$Case.PolicyType] = @([PSCustomObject]@{ Name = $Case.Policy })
        $script:Cache[$Case.RuleType] = @([PSCustomObject]@{
                Name = $Case.Rule; $Case.Link = $Case.Policy; State = 'Enabled'; Priority = 0; RecipientDomainIs = @('contoso.com')
                SentTo = $SentTo; SentToMemberOf = $SentToMemberOf; ExceptIfSentTo = @('vip@contoso.com')
            })
        $Definition = Get-Content -Raw -Path (Join-Path $script:RepoRoot "Config/BaselineStandards/Defender Standards/$($Case.Standard).json") | ConvertFrom-Json
        $Remediate = [PSCustomObject]@{
            policyCmdlet = $Definition.remediate.policyCmdlet
            ruleCmdlet   = $Definition.remediate.ruleCmdlet
            policyParams = [PSCustomObject]@{}
            ruleParams   = [PSCustomObject]@{ Priority = 0 }
        }
        $State = & $Definition.prepare -Item ([PSCustomObject]@{ Variables = [PSCustomObject]@{ name = $Case.Policy } }) -TenantFilter 'contoso.com'
        Invoke-CIPPBaselineExoPolicyRule -Remediate $Remediate -TenantFilter 'contoso.com' -Current $State.Current
        $State
    }
}

Describe 'ExoPolicyRule recipient inclusions' {
    BeforeEach {
        $script:Cache = @{ ExoAcceptedDomains = @([PSCustomObject]@{ Name = 'contoso.com'; DomainName = 'contoso.com' }) }
        Mock Get-CIPPBaselineCacheRows { $script:Cache[$Type] }
        Mock Get-CIPPTenantCapabilities { [PSCustomObject]@{ EXCHANGE_S_ENTERPRISE = $true } }
        Mock Write-LogMessage {}
        $script:Calls = [System.Collections.Generic.List[object]]::new()
        Mock New-ExoRequest { $script:Calls.Add([PSCustomObject]@{ Cmdlet = $cmdlet; Params = $cmdParams }) }
    }

    It '<Standard>: grades a user inclusion as drift, clears only that list and logs what it removed' -ForEach $script:Standards {
        $State = Invoke-Remediation $_ -SentTo @('pilot@contoso.com') -SentToMemberOf @()

        $State.Expected.rule.sentTo.Count | Should -Be 0
        $State.Current.rule.sentTo | Should -BeExactly @('pilot@contoso.com')
        $RuleWrite = $script:Calls.Where({ $_.Cmdlet -like 'Set-*Rule' })[0]
        $RuleWrite.Params.ContainsKey('SentTo') | Should -BeTrue
        $null -eq $RuleWrite.Params.SentTo | Should -BeTrue
        $RuleWrite.Params.ContainsKey('SentToMemberOf') | Should -BeFalse
        @($RuleWrite.Params.Keys -like 'ExceptIf*').Count | Should -Be 0
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $message -like "*$Rule*SentTo: pilot@contoso.com*" }
    }

    It '<Standard>: clears a group inclusion' -ForEach $script:Standards {
        $State = Invoke-Remediation $_ -SentTo $null -SentToMemberOf @('Pilot Group')

        $State.Current.rule.sentToMemberOf | Should -BeExactly @('Pilot Group')
        $RuleWrite = $script:Calls.Where({ $_.Cmdlet -like 'Set-*Rule' })[0]
        $RuleWrite.Params.ContainsKey('SentToMemberOf') | Should -BeTrue
        $RuleWrite.Params.ContainsKey('SentTo') | Should -BeFalse
    }

    It '<Standard>: sends neither list and logs nothing when the rule has no inclusions' -ForEach $script:Standards {
        $State = Invoke-Remediation $_ -SentTo $null -SentToMemberOf @()

        $State.Current.rule.sentTo.Count | Should -Be 0
        $State.Current.rule.sentToMemberOf.Count | Should -Be 0
        $RuleWrite = $script:Calls.Where({ $_.Cmdlet -like 'Set-*Rule' })[0]
        $RuleWrite.Params.ContainsKey('SentTo') | Should -BeFalse
        $RuleWrite.Params.ContainsKey('SentToMemberOf') | Should -BeFalse
        Should -Invoke Write-LogMessage -Times 0 -Exactly
    }

    It '<Standard>: the compare reports <Kind> drift on the rule and nothing else' -ForEach @(
        foreach ($Entry in $script:Standards) { foreach ($Kind in 'sentTo', 'sentToMemberOf') { $Entry + @{ Kind = $Kind } } }
    ) {
        $Values = @{ sentTo = $null; sentToMemberOf = $null }
        $Values[$Kind] = @('pilot@contoso.com')
        $State = Invoke-Remediation $_ -SentTo $Values.sentTo -SentToMemberOf $Values.sentToMemberOf

        $Diff = @(Compare-CIPPIntuneObject -ReferenceObject $State.Expected.rule -DifferenceObject $State.Current.rule -CompareType @() | Where-Object { $_ })
        $Diff.Property | Should -BeExactly @("$Kind.0")
    }

    It '<Standard>: the compare reports no rule drift without inclusions' -ForEach $script:Standards {
        $State = Invoke-Remediation $_ -SentTo $null -SentToMemberOf $null

        @(Compare-CIPPIntuneObject -ReferenceObject $State.Expected.rule -DifferenceObject $State.Current.rule -CompareType @() | Where-Object { $_ }).Count | Should -Be 0
    }

    It '<Standard>: clears both lists and names every removed entry in one log line' -ForEach $script:Standards {
        $null = Invoke-Remediation $_ -SentTo @('b@contoso.com', 'a@contoso.com') -SentToMemberOf @('Pilot Group', 'Other Group')

        $RuleWrite = $script:Calls.Where({ $_.Cmdlet -like 'Set-*Rule' })[0]
        $RuleWrite.Params.ContainsKey('SentTo') -and $null -eq $RuleWrite.Params.SentTo | Should -BeTrue
        $RuleWrite.Params.ContainsKey('SentToMemberOf') -and $null -eq $RuleWrite.Params.SentToMemberOf | Should -BeTrue
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter {
            $message -like '*a@contoso.com*' -and $message -like '*b@contoso.com*' -and $message -like '*Pilot Group*' -and $message -like '*Other Group*'
        }
    }

    It '<Standard>: logs no removal when the rule write fails' -ForEach $script:Standards {
        Mock New-ExoRequest { if ($cmdlet -like 'Set-*Rule') { throw 'The operation could not be performed.' } }

        { Invoke-Remediation $_ -SentTo @('pilot@contoso.com') -SentToMemberOf $null } | Should -Throw 'The operation could not be performed.'
        Should -Invoke Write-LogMessage -Times 0 -Exactly
    }

    It 'sends no rule call for the built-in Default spam policy' {
        $script:Cache['ExoHostedContentFilterPolicy'] = @([PSCustomObject]@{ Name = 'Default'; IsDefault = $true })
        $script:Cache['ExoHostedContentFilterRule'] = @([PSCustomObject]@{ Name = 'Default'; HostedContentFilterPolicy = 'Default'; State = 'Enabled'; Priority = 0; SentTo = @('pilot@contoso.com') })
        $State = Get-CIPPBaselineSpamFilterPolicyState -Item ([PSCustomObject]@{ Variables = [PSCustomObject]@{ name = 'Default' } }) -TenantFilter 'contoso.com'
        Invoke-CIPPBaselineExoPolicyRule -Remediate ([PSCustomObject]@{ policyCmdlet = 'HostedContentFilterPolicy'; ruleCmdlet = 'HostedContentFilterRule'; policyParams = [PSCustomObject]@{}; ruleParams = [PSCustomObject]@{ Priority = 0 } }) -TenantFilter 'contoso.com' -Current $State.Current

        $State.Expected.PSObject.Properties.Name | Should -Not -Contain 'rule'
        $script:Calls.Cmdlet | Should -BeExactly @('Set-HostedContentFilterPolicy')
    }
}
