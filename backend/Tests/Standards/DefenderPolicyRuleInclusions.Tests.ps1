# A user or group inclusion on the rule ANDs with the domain list, so the policy only applies to those
# recipients. The five Defender policy standards must clear it when they remediate.

BeforeDiscovery {
    $script:Standards = @(
        @{ Standard = 'SpamFilterPolicy'; Noun = 'HostedContentFilter'; Policy = 'CIPP Default Spam Filter Policy'; Rule = 'CIPP Default Spam Filter Policy' }
        @{ Standard = 'AntiPhishPolicy'; Noun = 'AntiPhish'; Policy = 'CIPP Default Anti-Phishing Policy'; Rule = 'CIPP Default Anti-Phishing Policy Rule' }
        @{ Standard = 'MalwareFilterPolicy'; Noun = 'MalwareFilter'; Policy = 'CIPP Default Malware Policy'; Rule = 'CIPP Default Malware Policy Rule' }
        @{ Standard = 'SafeAttachmentPolicy'; Noun = 'SafeAttachment'; Policy = 'CIPP Default Safe Attachment Policy'; Rule = 'CIPP Default Safe Attachment Policy Rule' }
        @{ Standard = 'SafeLinksPolicy'; Noun = 'SafeLinks'; Policy = 'CIPP Default SafeLinks Policy'; Rule = 'CIPP Default SafeLinks Policy_Rule' }
    )
}

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    function Test-CIPPStandardLicense { [CmdletBinding()] param($StandardName, $TenantFilter, $Preset, $RequiredCapabilities) $true }
    function Get-CIPPTenantCapabilities { [CmdletBinding()] param($TenantFilter) [pscustomobject]@{ ATP_ENTERPRISE = $true } }
    function New-ExoRequest { [CmdletBinding()] param($cmdlet, $cmdParams, $Select, $Anchor, $useSystemMailbox, $tenantid, $NoAuthCheck, $Compliance, $ApiVersion, $AvailableCmdlets, $ModuleVersion, $AsApp, $UseCertificate) }
    function ConvertTo-SafeArray { [CmdletBinding()] param($Field) @($Field) }
    function Write-LogMessage { [CmdletBinding()] param($API, $tenant, $message, $sev, $headers, $LogData) }
    function Write-StandardsAlert { [CmdletBinding()] param($message, $object, $tenant, $standardName, $standardId) }
    function Set-CIPPStandardsCompareField { [CmdletBinding()] param($FieldName, $FieldValue, $CurrentValue, $ExpectedValue, $TenantFilter) }
    function Get-NormalizedError { [CmdletBinding()] param($Message) $Message }

    foreach ($Name in 'SpamFilter', 'AntiPhish', 'MalwareFilter', 'SafeAttachment', 'SafeLinks') {
        . (Join-Path $RepoRoot "Modules/CIPPStandards/Public/Standards/Invoke-CIPPStandard${Name}Policy.ps1")
    }
}

Describe 'Defender policy standards clear recipient inclusions on the rule' {
    BeforeEach {
        $script:Calls = [System.Collections.Generic.List[object]]::new()
        Mock Write-LogMessage {}
        Mock New-ExoRequest {
            $script:Calls.Add([pscustomobject]@{ cmdlet = $cmdlet; cmdParams = $cmdParams })
            if ($cmdlet -eq 'Get-AcceptedDomain') { return [pscustomobject]@{ Name = 'contoso.com' } }
            if ($cmdlet -like 'Get-*Policy') { return [pscustomobject]@{ Name = $script:Case.Policy } }
            if ($cmdlet -like 'Get-*Rule') { return $script:RuleRow }
        }
    }

    It '<Standard>: clears a <Kind> inclusion and logs what it removed' -ForEach @(
        foreach ($Entry in $script:Standards) { foreach ($Kind in 'SentTo', 'SentToMemberOf') { $Entry + @{ Kind = $Kind } } }
    ) {
        $script:Case = $_
        $script:RuleRow = [pscustomobject]@{
            Name = $Rule; "${Noun}Policy" = $Policy; Priority = 0; State = 'Enabled'; RecipientDomainIs = @('contoso.com')
            SentTo = $null; SentToMemberOf = $null; ExceptIfSentTo = @('vip@contoso.com')
        }
        $script:RuleRow.$Kind = @('pilot@contoso.com')
        $Other = @('SentTo', 'SentToMemberOf').Where({ $_ -ne $Kind })[0]

        & "Invoke-CIPPStandard$Standard" -Tenant 'contoso.onmicrosoft.com' -Settings ([pscustomobject]@{ remediate = $true })

        $RuleWrite = $script:Calls.Where({ $_.cmdlet -eq "Set-${Noun}Rule" })[0]
        $RuleWrite | Should -Not -BeNullOrEmpty
        $RuleWrite.cmdParams.ContainsKey($Kind) | Should -BeTrue
        $null -eq $RuleWrite.cmdParams[$Kind] | Should -BeTrue
        $RuleWrite.cmdParams.ContainsKey($Other) | Should -BeFalse
        @($RuleWrite.cmdParams.Keys -like 'ExceptIf*').Count | Should -Be 0
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $message -like "*${Kind}: pilot@contoso.com*" }
    }

    It '<Standard>: leaves a correctly scoped rule without inclusions alone' -ForEach $script:Standards {
        $script:Case = $_
        $script:RuleRow = [pscustomobject]@{
            Name = $Rule; "${Noun}Policy" = $Policy; Priority = 0; State = 'Enabled'; RecipientDomainIs = @('contoso.com')
            SentTo = $null; SentToMemberOf = @()
        }

        & "Invoke-CIPPStandard$Standard" -Tenant 'contoso.onmicrosoft.com' -Settings ([pscustomobject]@{ remediate = $true })

        $script:Calls.Where({ $_.cmdlet -like '*-*Rule' -and $_.cmdlet -notlike 'Get-*' }).Count | Should -Be 0
    }

    It '<Standard>: logs no removal when the rule write fails' -ForEach $script:Standards {
        $script:Case = $_
        $script:RuleRow = [pscustomobject]@{
            Name = $Rule; "${Noun}Policy" = $Policy; Priority = 0; State = 'Enabled'; RecipientDomainIs = @('contoso.com')
            SentTo = @('a@contoso.com', 'b@contoso.com'); SentToMemberOf = @('Pilot Group')
        }
        Mock New-ExoRequest {
            if ($cmdlet -like 'Set-*Rule') { throw 'The operation could not be performed.' }
            if ($cmdlet -eq 'Get-AcceptedDomain') { return [pscustomobject]@{ Name = 'contoso.com' } }
            if ($cmdlet -like 'Get-*Policy') { return [pscustomobject]@{ Name = $script:Case.Policy } }
            if ($cmdlet -like 'Get-*Rule') { return $script:RuleRow }
        }

        & "Invoke-CIPPStandard$Standard" -Tenant 'contoso.onmicrosoft.com' -Settings ([pscustomobject]@{ remediate = $true })

        Should -Invoke Write-LogMessage -Times 0 -Exactly -ParameterFilter { $message -like 'Removed the user and group inclusions*' }
    }
}
