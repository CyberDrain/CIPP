# The CIS section 2 tests that were manual stubs or graded less than the v7 audit asks for.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    function Get-CIPPTestData { [CmdletBinding()] param($TenantFilter, $Type) }
    function Get-CIPPDbItem { [CmdletBinding()] param($TenantFilter, $Type, [switch]$CountsOnly) }
    function Get-CIPPDomainAnalyser { [CmdletBinding()] param($TenantFilter) }
    function Get-CIPPTenantCapabilities { [CmdletBinding()] param($TenantFilter) }
    function Test-CIPPStandardLicense { [CmdletBinding()] param($StandardName, $TenantFilter, $Preset, $RequiredCapabilities, [switch]$SkipLog) }
    function Add-CippTestResult { [CmdletBinding()] param($TenantFilter, $TestId, $TestType, $Status, $ResultMarkdown, $Risk, $Name, $UserImpact, $ImplementationEffort, $Category) }
    function Get-CippException { [CmdletBinding()] param($Exception) @{ NormalizedError = $Exception.Exception.Message } }

    foreach ($Id in '2_1_7', '2_1_8', '2_1_10', '2_1_12', '2_1_13', '2_1_15', '2_4_1', '2_4_4') {
        . (Join-Path $RepoRoot "Modules/CIPPTests/Public/Tests/CIS/Identity/Invoke-CippTestCIS_$Id.ps1")
    }
    $script:Tenant = 'contoso.onmicrosoft.com'
}

Describe 'CIS section 2 tests' {
    Context 'the anti-phishing policy (2.1.7)' {
        BeforeEach {
            $script:Data = @{}
            Mock Add-CippTestResult { }
            Mock Get-CIPPTestData { $script:Data[$Type] }
            Mock Test-CIPPStandardLicense { $true }
            $script:Policy = [PSCustomObject]@{
                Name = 'Office365 AntiPhish Default'; Enabled = $true; PhishThresholdLevel = 2
                EnableTargetedUserProtection = $true; EnableOrganizationDomainsProtection = $true
                EnableMailboxIntelligence = $true; EnableMailboxIntelligenceProtection = $true; EnableSpoofIntelligence = $true
                EnableFirstContactSafetyTips = $true; EnableSimilarUsersSafetyTips = $true; EnableSimilarDomainsSafetyTips = $true; EnableUnusualCharactersSafetyTips = $true
                TargetedUserProtectionAction = 'Quarantine'; MailboxIntelligenceProtectionAction = 'MoveToJmf'; TargetedDomainProtectionAction = 'Quarantine'; AuthenticationFailAction = 'Quarantine'
            }
            $script:Data['ExoAntiPhishPolicies'] = $script:Policy
        }

        It 'passes when every audited setting is in place' {
            Invoke-CippTestCIS_2_1_7 -Tenant $script:Tenant

            Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Passed' }
        }

        It 'fails and names <_> when it is off' -ForEach @('EnableTargetedUserProtection', 'EnableOrganizationDomainsProtection') {
            $script:Policy.$_ = $false

            Invoke-CippTestCIS_2_1_7 -Tenant $script:Tenant

            Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Failed' -and $ResultMarkdown -like "*| Office365 AntiPhish Default | $_ |*" }
        }

        It 'passes on a custom policy that is active through its rule' {
            $script:Policy.Enabled = $null
            $script:Data['ExoAntiPhishRules'] = [PSCustomObject]@{ AntiPhishPolicy = 'Office365 AntiPhish Default'; State = 'Enabled' }

            Invoke-CippTestCIS_2_1_7 -Tenant $script:Tenant

            Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Passed' }
        }

        It 'fails when no policy is enabled' {
            $script:Policy.Enabled = $false

            Invoke-CippTestCIS_2_1_7 -Tenant $script:Tenant

            Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Failed' -and $ResultMarkdown -eq 'No anti-phishing policy is enabled.' }
        }
    }

    Context 'SPF records (2.1.8)' {
        BeforeEach {
            Mock Add-CippTestResult { }
        }

        It 'is <Expected> for the record <Record>' -ForEach @(
            @{ Record = 'v=spf1 include:spf.protection.outlook.com -all'; Expected = 'Passed' }
            @{ Record = 'v=spf1 include:spf.protection.outlook.com ~all'; Expected = 'Passed' }
            @{ Record = 'v=spf1 include:spf.protection.outlook.com ?all'; Expected = 'Failed' }
            @{ Record = 'v=spf1 include:spf.protection.outlook.com +all'; Expected = 'Failed' }
            @{ Record = 'v=spf1 include:spf.protection.outlook.com'; Expected = 'Failed' }
            @{ Record = 'v=spf1 -all +all'; Expected = 'Failed' }
            @{ Record = 'v=spf1 -all ip4:192.0.2.1'; Expected = 'Failed' }
            @{ Record = 'v=spf1 -all '; Expected = 'Passed' }
            @{ Record = ''; Expected = 'Failed' }
        ) {
            Mock Get-CIPPDomainAnalyser { [PSCustomObject]@{ Domain = 'contoso.com'; ActualSPFRecord = $Record } }

            Invoke-CippTestCIS_2_1_8 -Tenant $script:Tenant

            Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq $Expected }
        }
    }

    Context 'DMARC records (2.1.10)' {
        BeforeEach {
            Mock Add-CippTestResult { }
        }

        It 'is <Expected> with policy <Policy>, pct=100 <Percent> and rua <Reporting>' -ForEach @(
            @{ Policy = 'Reject'; Percent = $true; Reporting = $true; Expected = 'Passed' }
            @{ Policy = 'Quarantine'; Percent = $true; Reporting = $true; Expected = 'Passed' }
            @{ Policy = 'None'; Percent = $true; Reporting = $true; Expected = 'Failed' }
            @{ Policy = 'Reject'; Percent = $false; Reporting = $true; Expected = 'Failed' }
            @{ Policy = 'Reject'; Percent = $true; Reporting = $false; Expected = 'Failed' }
            @{ Policy = 'Reject'; Percent = ''; Reporting = ''; Expected = 'Failed' }
        ) {
            Mock Get-CIPPDomainAnalyser { [PSCustomObject]@{ Domain = 'contoso.com'; DMARCPresent = $true; DMARCActionPolicy = $Policy; DMARCPercentagePass = $Percent; DMARCReportingActive = $Reporting } }

            Invoke-CippTestCIS_2_1_10 -Tenant $script:Tenant

            Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq $Expected }
        }
    }

    Context 'the connection filter IP allow list (2.1.12)' {
        BeforeEach {
            $script:Data = @{}
            Mock Add-CippTestResult { }
            Mock Get-CIPPTestData { $script:Data[$Type] }
        }

        It 'is <Expected> when the default policy allows <Case>' -ForEach @(
            @{ Case = 'no address'; AllowList = @(); Expected = 'Passed' }
            @{ Case = 'an address'; AllowList = @('203.0.113.7'); Expected = 'Failed' }
        ) {
            $script:Data['ExoHostedConnectionFilterPolicy'] = [PSCustomObject]@{ Identity = 'Default'; IsDefault = $true; IPAllowList = $AllowList; EnableSafeList = $false }

            Invoke-CippTestCIS_2_1_12 -Tenant $script:Tenant

            Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq $Expected -and ($Expected -eq 'Passed' -or $ResultMarkdown -like '*203.0.113.7*') }
        }

        It 'is skipped when the policy was never collected' {
            Invoke-CippTestCIS_2_1_12 -Tenant $script:Tenant

            Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Skipped' }
        }
    }

    Context 'the connection filter safe list (2.1.13)' {
        BeforeEach {
            $script:Data = @{}
            Mock Add-CippTestResult { }
            Mock Get-CIPPTestData { $script:Data[$Type] }
        }

        It 'is <Expected> when the safe list is <SafeList>' -ForEach @(
            @{ SafeList = $false; Expected = 'Passed' }
            @{ SafeList = $true; Expected = 'Failed' }
        ) {
            $script:Data['ExoHostedConnectionFilterPolicy'] = [PSCustomObject]@{ Identity = 'Default'; IsDefault = $true; IPAllowList = @(); EnableSafeList = $SafeList }

            Invoke-CippTestCIS_2_1_13 -Tenant $script:Tenant

            Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq $Expected }
        }

        It 'is skipped when the policy was never collected' {
            Invoke-CippTestCIS_2_1_13 -Tenant $script:Tenant

            Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Skipped' }
        }
    }

    Context 'outbound spam limits (2.1.15)' {
        BeforeEach {
            $script:Data = @{}
            Mock Add-CippTestResult { }
            Mock Get-CIPPTestData { $script:Data[$Type] }
        }

        It 'is <Expected> with action <Action>, recipients <Recipients> and <External> external an hour' -ForEach @(
            @{ Action = 'BlockUser'; Recipients = @('soc@contoso.com'); External = 500; Expected = 'Passed' }
            @{ Action = 'BlockUserForToday'; Recipients = @('soc@contoso.com'); External = 500; Expected = 'Failed' }
            @{ Action = 'BlockUser'; Recipients = @(); External = 500; Expected = 'Failed' }
            @{ Action = 'BlockUser'; Recipients = @('soc@contoso.com'); External = 501; Expected = 'Failed' }
        ) {
            $script:Data['ExoHostedOutboundSpamFilterPolicy'] = [PSCustomObject]@{ Identity = 'Default'; IsDefault = $true; RecipientLimitExternalPerHour = $External; RecipientLimitInternalPerHour = 1000; RecipientLimitPerDay = 1000; ActionWhenThresholdReached = $Action; NotifyOutboundSpamRecipients = $Recipients }

            Invoke-CippTestCIS_2_1_15 -Tenant $script:Tenant

            Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq $Expected }
        }

        It 'is skipped when only a custom policy is cached' {
            $script:Data['ExoHostedOutboundSpamFilterPolicy'] = [PSCustomObject]@{ Identity = 'Custom'; IsDefault = $false; RecipientLimitExternalPerHour = 500; RecipientLimitInternalPerHour = 1000; RecipientLimitPerDay = 1000; ActionWhenThresholdReached = 'BlockUser'; NotifyOutboundSpamRecipients = @('soc@contoso.com') }

            Invoke-CippTestCIS_2_1_15 -Tenant $script:Tenant

            Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Skipped' }
        }
    }

    Context 'priority account protection (2.4.1)' {
        BeforeEach {
            $script:Data = @{}
            Mock Add-CippTestResult { }
            Mock Get-CIPPTestData { $script:Data[$Type] }
            $script:Counts = @{}
            Mock Get-CIPPDbItem { $script:Counts[$Type] }
            Mock Test-CIPPStandardLicense { $true }
            $script:Alert = {
                param($ThreatType, [hashtable]$Override = @{})
                $Alert = @{ Name = "Priority $ThreatType"; ThreatType = $ThreatType; RecipientTags = @('Priority account'); Severity = 'High'; Filter = "(Mail.Direction -eq 'Inbound') -and (Mail.Recipients.Tags -like 'Priority account')"; NotificationEnabled = $true; NotifyUser = @('soc@contoso.com'); Disabled = $false }
                foreach ($Key in $Override.Keys) { $Alert[$Key] = $Override[$Key] }
                [PSCustomObject]$Alert
            }
            $script:Data['ExoEmailTenantSettings'] = [PSCustomObject]@{ EnablePriorityAccountProtection = $true }
            $script:Data['ExoProtectionAlert'] = @(
                (& $script:Alert 'Malware'), (& $script:Alert 'Phish')
                [PSCustomObject]@{ Name = 'Built-in malware alert'; ThreatType = 'Malware'; RecipientTags = $null; Severity = 'Informational'; Filter = 'Mail.IsSystemZappedMalware -eq 1'; NotificationEnabled = $false; NotifyUser = 'TenantAdmins'; Disabled = $false }
            )
        }

        It 'passes with the setting on and a compliant malware and phish alert policy' {
            Invoke-CippTestCIS_2_4_1 -Tenant $script:Tenant

            Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Passed' -and $ResultMarkdown -like '*Priority Malware*Priority Phish*' }
        }

        It 'fails when priority account protection is off' {
            $script:Data['ExoEmailTenantSettings'].EnablePriorityAccountProtection = $false

            Invoke-CippTestCIS_2_4_1 -Tenant $script:Tenant

            Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Failed' -and $ResultMarkdown -like '*EnablePriorityAccountProtection*' -and $ResultMarkdown -notlike '*ThreatType*' }
        }

        It 'fails when the <ThreatType> alert policy is missing' -ForEach @(
            @{ ThreatType = 'Malware'; Other = 'Phish' }
            @{ ThreatType = 'Phish'; Other = 'Malware' }
        ) {
            $script:Data['ExoProtectionAlert'] = @(& $script:Alert $Other)

            Invoke-CippTestCIS_2_4_1 -Tenant $script:Tenant

            Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Failed' -and $ResultMarkdown -like "*ThreatType $ThreatType*" -and $ResultMarkdown -notlike "*ThreatType $Other*" }
        }

        It 'fails when the alert policies were collected and there are none' {
            $script:Data.Remove('ExoProtectionAlert')
            $script:Counts['ExoProtectionAlert'] = [PSCustomObject]@{ DataCount = 0 }

            Invoke-CippTestCIS_2_4_1 -Tenant $script:Tenant

            Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Failed' -and $ResultMarkdown -like '*ThreatType Malware*ThreatType Phish*' }
        }

        It 'fails for the phish alert policy when its <Case>' -ForEach @(
            @{ Case = 'severity is not High'; Override = @{ Severity = 'Medium' } }
            @{ Case = 'filter is not inbound'; Override = @{ Filter = "Mail.Recipients.Tags -like 'Priority account'" } }
            @{ Case = 'recipient tag is another tag'; Override = @{ RecipientTags = @('Finance') } }
            @{ Case = 'notifications are off'; Override = @{ NotificationEnabled = $false } }
            @{ Case = 'recipient is not a mailbox'; Override = @{ NotifyUser = 'TenantAdmins' } }
            @{ Case = 'recipient is half an address'; Override = @{ NotifyUser = @('soc@') } }
            @{ Case = 'policy is disabled'; Override = @{ Disabled = $true } }
        ) {
            $script:Data['ExoProtectionAlert'] = @((& $script:Alert 'Malware'), (& $script:Alert 'Phish' $Override))

            Invoke-CippTestCIS_2_4_1 -Tenant $script:Tenant

            Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Failed' -and $ResultMarkdown -like '*ThreatType Phish*' -and $ResultMarkdown -notlike '*ThreatType Malware*' }
        }

        It 'is skipped when <_> was never collected' -ForEach @('ExoEmailTenantSettings', 'ExoProtectionAlert') {
            $script:Data.Remove($_)

            Invoke-CippTestCIS_2_4_1 -Tenant $script:Tenant

            Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Skipped' -and $ResultMarkdown -like "$_ cache not found*" }
        }

        It 'is unlicensed without Defender for Office 365' {
            Mock Test-CIPPStandardLicense { $false }

            Invoke-CippTestCIS_2_4_1 -Tenant $script:Tenant

            Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Unlicensed' }
        }

        It 'reports a failed licence lookup instead of unlicensed' {
            Mock Get-CIPPTenantCapabilities { throw 'Capabilities unavailable' }
            Mock Test-CIPPStandardLicense { $false }

            Invoke-CippTestCIS_2_4_1 -Tenant $script:Tenant

            Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Failed' -and $ResultMarkdown -like '*Capabilities unavailable*' }
        }
    }

    Context 'Teams zero-hour auto purge (2.4.4)' {
        BeforeEach {
            $script:Data = @{}
            Mock Add-CippTestResult { }
            Mock Get-CIPPTestData { $script:Data[$Type] }
            $script:Counts = @{}
            Mock Get-CIPPDbItem { $script:Counts[$Type] }
            Mock Test-CIPPStandardLicense { $true }
            $script:Data['ExoTeamsProtectionPolicy'] = [PSCustomObject]@{ Name = 'Default Teams Protection Policy'; ZapEnabled = $true }
            $script:Counts['ExoTeamsProtectionPolicyRule'] = [PSCustomObject]@{ DataCount = 0 }
        }

        It 'passes when ZAP is on and the tenant has no rule' {
            Invoke-CippTestCIS_2_4_4 -Tenant $script:Tenant

            Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Passed' }
        }

        It 'fails when ZAP is off' {
            $script:Data['ExoTeamsProtectionPolicy'].ZapEnabled = $false

            Invoke-CippTestCIS_2_4_4 -Tenant $script:Tenant

            Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Failed' -and $ResultMarkdown -like '*ZapEnabled is off*' }
        }

        It 'fails when a rule excludes <Property>' -ForEach @(
            @{ Property = 'ExceptIfSentTo' }
            @{ Property = 'ExceptIfSentToMemberOf' }
            @{ Property = 'ExceptIfRecipientDomainIs' }
        ) {
            $script:Data['ExoTeamsProtectionPolicyRule'] = [PSCustomObject]@{ Name = 'Teams Protection Policy Rule'; $Property = @('excluded') }

            Invoke-CippTestCIS_2_4_4 -Tenant $script:Tenant

            Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Failed' -and $ResultMarkdown -like "*'Teams Protection Policy Rule' excludes*" }
        }

        It 'passes when the rule has no exclusion' {
            $script:Data['ExoTeamsProtectionPolicyRule'] = [PSCustomObject]@{ Name = 'Teams Protection Policy Rule'; ExceptIfSentTo = @(); ExceptIfSentToMemberOf = $null }

            Invoke-CippTestCIS_2_4_4 -Tenant $script:Tenant

            Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Passed' }
        }

        It 'is skipped when the <Case> was never collected' -ForEach @(
            @{ Case = 'policy'; Type = 'ExoTeamsProtectionPolicy' }
            @{ Case = 'rule'; Type = 'ExoTeamsProtectionPolicyRule' }
        ) {
            $script:Data.Remove($Type)
            $script:Counts.Remove($Type)

            Invoke-CippTestCIS_2_4_4 -Tenant $script:Tenant

            Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Skipped' -and $ResultMarkdown -like "$Type cache not found*" }
        }

        It 'is unlicensed without Defender for Office 365' {
            Mock Test-CIPPStandardLicense { $false }

            Invoke-CippTestCIS_2_4_4 -Tenant $script:Tenant

            Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Unlicensed' }
        }

        It 'reports a failed licence lookup instead of unlicensed' {
            Mock Get-CIPPTenantCapabilities { throw 'Capabilities unavailable' }
            Mock Test-CIPPStandardLicense { $false }

            Invoke-CippTestCIS_2_4_4 -Tenant $script:Tenant

            Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Failed' -and $ResultMarkdown -like '*Capabilities unavailable*' }
        }
    }
}
