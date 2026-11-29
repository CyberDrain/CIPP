# Pester tests for the AppProtection branch of Get-CIPPIntunePolicy: the lookup must read every
# collection AppProtection templates deploy to, or the standard reports a deployed policy as missing.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    function New-GraphBulkRequest { [CmdletBinding()] param($Requests, $tenantid, $NoAuthCheck, $scope, $asapp) }
    function Write-LogMessage { [CmdletBinding()] param($message, $tenant, $API, $tenantId, $headers, $user, $sev, $Sev2, $LogData) }
    function Get-CippException { [CmdletBinding()] param($Exception) }

    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Get-CIPPIntunePolicy.ps1')
}

Describe 'Get-CIPPIntunePolicy -TemplateType AppProtection' {
    BeforeEach {
        Mock -CommandName New-GraphBulkRequest -MockWith {
            @(
                [PSCustomObject]@{ id = 'AndroidPolicies'; body = [PSCustomObject]@{ value = @() } }
                [PSCustomObject]@{ id = 'iOSPolicies'; body = [PSCustomObject]@{ value = @([PSCustomObject]@{ id = 'T_ios'; displayName = 'iOS APP' }) } }
                [PSCustomObject]@{ id = 'AppConfigPolicies'; body = [PSCustomObject]@{ value = @([PSCustomObject]@{ id = 'A_cfg'; displayName = 'Outlook - Focused Inbox' }) } }
            )
        }
    }

    It 'finds a managed app configuration by <By>' -ForEach @(
        @{ By = 'display name'; Params = @{ DisplayName = 'Outlook - Focused Inbox' } }
        @{ By = 'id'; Params = @{ PolicyId = 'A_cfg' } }
    ) {
        $Policy = Get-CIPPIntunePolicy -TemplateType 'AppProtection' -tenantFilter 'contoso.onmicrosoft.com' @Params

        $Policy.id | Should -Be 'A_cfg'
        $Policy.'@odata.type' | Should -Be '#microsoft.graph.targetedManagedAppConfiguration'
        $Policy.cippconfiguration | Should -Not -BeNullOrEmpty
        Should -Invoke New-GraphBulkRequest -Times 1 -Exactly -ParameterFilter {
            @($Requests.url) -contains 'deviceAppManagement/targetedManagedAppConfigurations'
        }
    }

    It 'lists managed app configurations with the protection policies' {
        $All = @(Get-CIPPIntunePolicy -TemplateType 'AppProtection' -tenantFilter 'contoso.onmicrosoft.com')

        @($All.id) | Should -Be @('T_ios', 'A_cfg')
    }
}
