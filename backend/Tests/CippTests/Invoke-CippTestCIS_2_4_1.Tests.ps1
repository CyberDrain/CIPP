# CIS 2.4.1 was a manual stub.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    function Get-CIPPTestData { [CmdletBinding()] param($TenantFilter, $Type) }
    function Get-CIPPDbItem { [CmdletBinding()] param($TenantFilter, $Type, [switch]$CountsOnly) }
    function Get-CIPPTenantCapabilities { [CmdletBinding()] param($TenantFilter) }
    function Test-CIPPStandardLicense { [CmdletBinding()] param($StandardName, $TenantFilter, $Preset, [switch]$SkipLog) }
    function Add-CippTestResult { [CmdletBinding()] param($TenantFilter, $TestId, $TestType, $Status, $ResultMarkdown, $Risk, $Name, $UserImpact, $ImplementationEffort, $Category) }
    function Get-CippException { [CmdletBinding()] param($Exception) @{ NormalizedError = $Exception.Exception.Message } }

    . (Join-Path $RepoRoot 'Modules/CIPPTests/Public/Tests/CIS/Identity/Invoke-CippTestCIS_2_4_1.ps1')
    $script:Tenant = 'contoso.onmicrosoft.com'
}

Describe 'Invoke-CippTestCIS_2_4_1' {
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
