BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/SecuritySimulations/Get-CIPPCAWhatIfVerdict.ps1')

    function Get-StrengthPolicy([string]$Id, [string[]]$Combinations) {
        [PSCustomObject]@{
            displayName   = "Strength $Id"
            state         = 'enabled'
            policyApplies = $true
            grantControls = [PSCustomObject]@{
                operator               = 'OR'
                builtInControls        = @()
                authenticationStrength = [PSCustomObject]@{ id = $Id; allowedCombinations = $Combinations }
            }
        }
    }
}

Describe 'Get-CIPPCAWhatIfVerdict authentication strength' {
    It 'treats the built-in Multifactor authentication strength as MFA an attacker with MFA satisfies' {
        $Policy = Get-StrengthPolicy '00000000-0000-0000-0000-000000000002' @('fido2', 'windowsHelloForBusiness', 'password,microsoftAuthenticatorPush', 'password,sms')
        $Verdict = Get-CIPPCAWhatIfVerdict -Policies @($Policy) -AttackerCanSatisfy @('mfa')
        $Verdict.verdict | Should -Be 'allowed'
        $Verdict.detail | Should -Be 'grantSatisfied'
        $Verdict.requiredControls | Should -Be @('mfa')
    }

    It 'still stops an attacker without MFA' {
        $Policy = Get-StrengthPolicy '00000000-0000-0000-0000-000000000002' @('password,microsoftAuthenticatorPush')
        (Get-CIPPCAWhatIfVerdict -Policies @($Policy) -AttackerCanSatisfy @()).detail | Should -Be 'challenged'
    }

    It 'stops an attacker with MFA when every allowed combination is phishing-resistant' {
        foreach ($Policy in @(
                (Get-StrengthPolicy '00000000-0000-0000-0000-000000000004' @()),
                (Get-StrengthPolicy 'b1f2c3d4-0000-4000-8000-000000000001' @('fido2', 'windowsHelloForBusiness', 'x509CertificateMultiFactor')))) {
            $Verdict = Get-CIPPCAWhatIfVerdict -Policies @($Policy) -AttackerCanSatisfy @('mfa') -Expected 'phishingResistant'
            $Verdict.detail | Should -Be 'challenged'
            $Verdict.meetsExpectation | Should -BeTrue
        }
    }
}

Describe 'Get-CIPPCAWhatIfVerdict location-based policies' {
    BeforeAll {
        $script:Country = 'c0000000-0000-0000-0000-000000000001'
        $script:Office = 'a0000000-0000-0000-0000-000000000002'
        function Get-Policy([string]$Name, [string]$State, [string[]]$Controls, $Locations) {
            [PSCustomObject]@{
                displayName   = $Name
                state         = $State
                policyApplies = $true
                conditions    = [PSCustomObject]@{ locations = $Locations }
                grantControls = [PSCustomObject]@{ operator = 'OR'; builtInControls = $Controls }
            }
        }
        $script:CountryBlock = Get-Policy 'Block outside allowed countries' 'enabled' @('block') ([PSCustomObject]@{ includeLocations = @('All'); excludeLocations = @($Country) })
        $script:DeviceCodeReportOnly = Get-Policy 'Block device code flow' 'enabledForReportingButNotEnforced' @('block') $null
        $script:DeviceCodeBlock = Get-Policy 'Block device code flow' 'enabled' @('block') $null
    }

    It 'does not count a country block when the attacker picks the location' {
        $Verdict = Get-CIPPCAWhatIfVerdict -Policies @($CountryBlock, $DeviceCodeReportOnly) -AttackerCanSatisfy @('mfa') -AttackerPicksLocation -CountryLocationIds @($Country)
        $Verdict.verdict | Should -Be 'allowed'
        $Verdict.detail | Should -Be 'noPolicy'
        $Verdict.blockedBy | Should -BeNullOrEmpty
        $Verdict.reportOnlyWouldStop | Should -Be @('Block device code flow')
        $Verdict.policies[0].result | Should -BeLike 'Location-based - not counted*'
    }

    It 'is prevented by an enforced device code block alongside the country block' {
        $Verdict = Get-CIPPCAWhatIfVerdict -Policies @($CountryBlock, $DeviceCodeBlock) -AttackerCanSatisfy @('mfa') -AttackerPicksLocation -CountryLocationIds @($Country)
        $Verdict.verdict | Should -Be 'blocked'
        $Verdict.blockedBy | Should -Be @('Block device code flow')
    }

    It 'does not count a policy that targets specific locations, such as a blocked IP range' {
        $Policy = Get-Policy 'Block listed ranges' 'enabled' @('block') ([PSCustomObject]@{ includeLocations = @($Office); excludeLocations = @() })
        (Get-CIPPCAWhatIfVerdict -Policies @($Policy) -AttackerCanSatisfy @('mfa') -AttackerPicksLocation -CountryLocationIds @()).verdict | Should -Be 'allowed'
    }

    It 'still counts a policy that only excludes IP ranges or trusted locations' {
        $Policy = Get-Policy 'Block outside the office' 'enabled' @('block') ([PSCustomObject]@{ includeLocations = @('All'); excludeLocations = @($Office, 'AllTrusted') })
        (Get-CIPPCAWhatIfVerdict -Policies @($Policy) -AttackerCanSatisfy @('mfa') -AttackerPicksLocation -CountryLocationIds @($Country)).verdict | Should -Be 'blocked'
    }

    It 'counts the country block when the scenario tests the location control' {
        $Verdict = Get-CIPPCAWhatIfVerdict -Policies @($CountryBlock) -AttackerCanSatisfy @('mfa') -CountryLocationIds @($Country)
        $Verdict.verdict | Should -Be 'blocked'
        $Verdict.blockedBy | Should -Be @('Block outside allowed countries')
    }
}
