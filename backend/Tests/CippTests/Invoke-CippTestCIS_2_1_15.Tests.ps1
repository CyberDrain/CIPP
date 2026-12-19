# CIS 2.1.15 accepted BlockUserForToday, no notification recipient and a custom policy in place of the default.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    function Get-CIPPTestData { [CmdletBinding()] param($TenantFilter, $Type) }
    function Add-CippTestResult { [CmdletBinding()] param($TenantFilter, $TestId, $TestType, $Status, $ResultMarkdown, $Risk, $Name, $UserImpact, $ImplementationEffort, $Category) }
    function Get-CippException { [CmdletBinding()] param($Exception) @{ NormalizedError = $Exception.Exception.Message } }

    . (Join-Path $RepoRoot 'Modules/CIPPTests/Public/Tests/CIS/Identity/Invoke-CippTestCIS_2_1_15.ps1')
    $script:Tenant = 'contoso.onmicrosoft.com'
}

Describe 'Invoke-CippTestCIS_2_1_15' {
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
