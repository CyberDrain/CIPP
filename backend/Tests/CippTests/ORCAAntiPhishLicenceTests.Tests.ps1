# Impersonation protection, mailbox intelligence, impersonation safety tips and the phishing threshold are only in
# Defender for Office 365 anti-phishing policies, so a tenant without it must not fail on them.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    function Get-CIPPTenantCapabilities { [CmdletBinding()] param($TenantFilter) }
    function Get-CIPPTestData { [CmdletBinding()] param($TenantFilter, $Type) }
    function Add-CippTestResult { [CmdletBinding()] param($TenantFilter, $TestId, $TestType, $Status, $ResultMarkdown, $Risk, $Name, $UserImpact, $ImplementationEffort, $Category) }
    function Write-LogMessage { [CmdletBinding()] param($API, $tenant, $message, $sev, $LogData) }
    function Get-CippException { [CmdletBinding()] param($Exception) @{ NormalizedError = $Exception.Exception.Message } }

    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Functions/Test-CIPPStandardLicense.ps1')
    foreach ($Id in 115, 116, 119, 123, 220, 221, 222, 223, 224) {
        . (Join-Path $RepoRoot "Modules/CIPPTests/Public/Tests/ORCA/Identity/Invoke-CippTestORCA$Id.ps1")
    }
}

Describe 'ORCA<Id> licensing' -ForEach @(
    @{ Id = 115 }, @{ Id = 116 }, @{ Id = 119 }, @{ Id = 123 }, @{ Id = 220 }, @{ Id = 221 }, @{ Id = 222 }, @{ Id = 223 }, @{ Id = 224 }
) {
    BeforeEach {
        Mock Add-CippTestResult { $script:Status = $Status; $script:Markdown = $ResultMarkdown }
        Mock Get-CIPPTestData { [PSCustomObject]@{ Identity = 'Office365 AntiPhish Default'; PhishThresholdLevel = 1 } }
    }

    It 'is <Expected> with <Plan>' -ForEach @(
        @{ Plan = 'EXCHANGE_S_STANDARD'; Expected = 'Unlicensed' }
        @{ Plan = 'ATP_ENTERPRISE'; Expected = 'Failed' }
    ) {
        Mock Get-CIPPTenantCapabilities { [PSCustomObject]@{ $Plan = $true } }

        & "Invoke-CippTestORCA$Id" -Tenant 'contoso.com'

        $script:Status | Should -Be $Expected
    }

    It 'reports a failed licence lookup instead of unlicensed' {
        Mock Get-CIPPTenantCapabilities { throw 'Capabilities unavailable' }

        & "Invoke-CippTestORCA$Id" -Tenant 'contoso.com'

        $script:Markdown | Should -BeLike '*Capabilities unavailable*'
    }
}
