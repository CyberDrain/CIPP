# Runs the IntuneTemplate prepare hook with the real policy matcher and comparer: a template that uses
# a reusable setting must match the tenant copy its policy uses, and drift when that setting is missing.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    function Get-CippTable { param($tablename) @{} }
    function Get-CIPPAzDataTableEntity { param($Filter) $script:TemplateRow }
    function Get-CIPPTextReplacement { param($TenantFilter, $Text, [switch]$EscapeForJson) $Text }
    function Select-CIPPIntuneAvailableSetting { param($Policy, $TenantFilter) $Policy }
    function New-CIPPDbRequest { param($TenantFilter, $Type) $script:Policies }
    function Get-CIPPBaselineCacheRows { param($TenantFilter, $Type, $Fields) $script:TenantSettings }
    function Get-CIPPIntuneDefinitionIndex { return $null }
    function New-GraphPOSTRequest { param($uri, $tenantid, $type, $body) }
    function Write-LogMessage { param($API, $tenant, $message, $sev) }

    $Core = Join-Path $RepoRoot 'Modules/CIPPCore/Public'
    foreach ($Name in 'Get-CIPPIntuneTemplateType', 'Get-CIPPIntunePolicyName', 'Repair-CIPPIntuneTemplateNesting', 'Compare-CIPPIntuneObject', 'Find-CIPPFuzzyPolicyMatch', 'Get-CIPPLevenshteinDistance') {
        Get-ChildItem $Core -Recurse -Filter "$Name.ps1" | ForEach-Object { . $_.FullName }
    }
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/ConvertTo-CIPPODataFilterValue.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPBaselines/Public/PrepareHooks/Get-CIPPBaselineIntuneTemplateState.ps1')

    $script:Tpl1 = '11111111-1111-4111-8111-111111111111'
    $script:Tpl2 = '22222222-2222-4222-8222-222222222222'
    $script:Source1 = '33333333-3333-4333-8333-333333333333'
    $script:CopyA = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'
    $script:CopyB = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb'
    $script:Other = 'cccccccc-cccc-4ccc-8ccc-cccccccccccc'

    function New-FirewallPolicy([string[]]$ReusableIds, [string]$Name = 'Firewall rules') {
        [PSCustomObject]@{
            name              = $Name
            description       = ''
            platforms         = 'windows10'
            technologies      = 'mdm,microsoftSense'
            templateReference = [PSCustomObject]@{ templateId = '' }
            settings          = @([PSCustomObject]@{
                    id              = '0'
                    settingInstance = [PSCustomObject]@{
                        '@odata.type'                = '#microsoft.graph.deviceManagementConfigurationSimpleSettingCollectionInstance'
                        settingDefinitionId          = 'vendor_msft_firewall_mdmstore_firewallrules_{firewallrulename}_remoteaddressdynamickeywords'
                        simpleSettingCollectionValue = @(foreach ($Id in $ReusableIds) {
                                [PSCustomObject]@{ '@odata.type' = '#microsoft.graph.deviceManagementConfigurationReferenceSettingValue'; value = $Id }
                            })
                    }
                })
        }
    }

    function Set-Template([string[]]$ReusableIds, [object[]]$ReusableSettings) {
        $script:TemplateRow = [PSCustomObject]@{
            RowKey = 'tpl-policy'
            JSON   = [PSCustomObject]@{
                Displayname      = 'Firewall rules'
                Description      = ''
                Type             = 'Catalog'
                GUID             = 'tpl-policy'
                RAWJson          = New-FirewallPolicy $ReusableIds | ConvertTo-Json -Depth 20 -Compress
                ReusableSettings = $ReusableSettings
            } | ConvertTo-Json -Depth 20 -Compress
        }
    }

    function Get-State([int]$Distance = 0) {
        $Item = [PSCustomObject]@{ Variables = [PSCustomObject]@{ intuneTemplate = 'tpl-policy'; levenshteinDistance = $Distance } }
        Get-CIPPBaselineIntuneTemplateState -Item $Item -TenantFilter 'contoso.onmicrosoft.com'
    }

    function Get-Drift([int]$Distance = 0) {
        $State = Get-State $Distance
        @(Compare-CIPPIntuneObject -ReferenceObject $State.Expected -DifferenceObject $State.Current -compareType 'Catalog').Where({ $_ })
    }
}

Describe 'Get-CIPPBaselineIntuneTemplateState reusable settings' {
    BeforeEach {
        Mock New-GraphPOSTRequest { throw 'the hook must not write to the tenant' }
        Set-Template $script:Tpl1 @(@{ displayName = 'Remote hosts'; templateId = $script:Tpl1; sourceId = $script:Source1 })
        $script:TenantSettings = @([PSCustomObject]@{ id = $script:CopyA; displayName = 'Remote hosts' })
        $script:Policies = @(New-FirewallPolicy $script:CopyA)
    }

    AfterEach { Should -Invoke New-GraphPOSTRequest -Times 0 -Exactly }

    It 'matches a policy that uses the tenant copy of the setting' {
        Get-Drift | Should -BeNullOrEmpty
    }

    It 'fails when the reusable settings cache cannot be read' {
        Mock Get-CIPPBaselineCacheRows { throw 'cache read failed' }
        { Get-Drift } | Should -Throw '*cache read failed*'
    }

    It 'matches when the template still holds the source tenant id' {
        Set-Template $script:Source1 @(@{ displayName = 'Remote hosts'; templateId = $script:Tpl1; sourceId = $script:Source1 })
        Get-Drift | Should -BeNullOrEmpty
    }

    It 'still reads the <Shape> reference shape' -ForEach @(
        @{ Shape = 'GUID'; Reference = @{ DisplayName = 'Remote hosts'; GUID = '11111111-1111-4111-8111-111111111111' } }
        @{ Shape = 'id'; Reference = @{ name = 'Remote hosts'; id = '11111111-1111-4111-8111-111111111111' } }
        @{ Shape = 'Setting.displayName'; Reference = @{ Setting = @{ displayName = 'Remote hosts' }; id = '11111111-1111-4111-8111-111111111111' } }
    ) {
        Set-Template $script:Tpl1 @($Reference)
        Get-Drift | Should -BeNullOrEmpty
    }

    It 'matches whichever copy the policy uses when several share the name' {
        $script:TenantSettings = @($script:CopyA, $script:CopyB | ForEach-Object { [PSCustomObject]@{ id = $_; displayName = 'Remote hosts' } })
        $script:Policies = @(New-FirewallPolicy $script:CopyB)
        Get-Drift | Should -BeNullOrEmpty
    }

    It 'matches the copy used by a policy found by fuzzy name' {
        $script:TenantSettings = @($script:CopyA, $script:CopyB | ForEach-Object { [PSCustomObject]@{ id = $_; displayName = 'Remote hosts' } })
        $script:Policies = @(New-FirewallPolicy $script:CopyB 'Firewall rules1')
        Get-Drift 2 | Should -BeNullOrEmpty
    }

    It 'resolves each reusable setting on its own' {
        Set-Template $script:Tpl1, $script:Tpl2 @(
            @{ displayName = 'Remote hosts'; templateId = $script:Tpl1; sourceId = $script:Source1 }
            @{ displayName = 'Other hosts'; templateId = $script:Tpl2; sourceId = 'src-2' }
        )
        $script:TenantSettings = @(
            [PSCustomObject]@{ id = $script:CopyA; displayName = 'Remote hosts' }
            [PSCustomObject]@{ id = $script:CopyB; displayName = 'Remote hosts' }
            [PSCustomObject]@{ id = $script:Other; displayName = 'Other hosts' }
        )
        $script:Policies = @(New-FirewallPolicy $script:CopyB, $script:Other)
        Get-Drift | Should -BeNullOrEmpty
    }

    It 'matches a policy that uses two settings with the same name' {
        Set-Template $script:Tpl1, $script:Tpl2 @(
            @{ displayName = 'Remote hosts'; templateId = $script:Tpl1; sourceId = $script:Source1 }
            @{ displayName = 'Remote hosts'; templateId = $script:Tpl2; sourceId = 'src-2' }
        )
        $script:TenantSettings = @($script:CopyA, $script:CopyB | ForEach-Object { [PSCustomObject]@{ id = $_; displayName = 'Remote hosts' } })
        $script:Policies = @(New-FirewallPolicy $script:CopyA, $script:CopyB)
        Get-Drift | Should -BeNullOrEmpty
    }

    It 'handles quotes and letter case in the setting name' {
        Set-Template $script:Tpl1 @(@{ displayName = 'Remote "hosts" \ $1'; templateId = $script:Tpl1; sourceId = $script:Source1 })
        $script:TenantSettings = @([PSCustomObject]@{ id = $script:CopyA; displayName = 'remote "HOSTS" \ $1' })
        Get-Drift | Should -BeNullOrEmpty
    }

    It 'drifts when the policy uses none of the copies' {
        $script:TenantSettings = @($script:CopyB, $script:CopyA | ForEach-Object { [PSCustomObject]@{ id = $_; displayName = 'Remote hosts' } })
        $script:Policies = @(New-FirewallPolicy $script:Other)
        Get-Drift | Should -Not -BeNullOrEmpty
    }

    It 'drifts when the tenant does not have the setting' {
        $script:TenantSettings = @([PSCustomObject]@{ id = $script:Other; displayName = 'Other hosts' })
        $script:Policies = @(New-FirewallPolicy $script:Other)
        Get-Drift | Should -Not -BeNullOrEmpty
    }

    It 'names the setting in the drift' {
        $script:Policies = @(New-FirewallPolicy $script:Other)
        (Get-Drift).ExpectedValue | Should -Be 'Remote hosts'
    }

    It 'refreshes the reusable settings after a remediation' {
        $Definition = Get-Content (Join-Path $RepoRoot 'Config/BaselineStandards/Templates/IntuneTemplate.json') -Raw | ConvertFrom-Json
        $Definition.remediate.refreshCaches | Should -Be @($Definition.read.freshnessType, 'IntuneAppProtectionPolicies', 'IntunePolicies', 'IntuneReusableSettings')
    }

    It 'reports a missing policy as missing' {
        $script:Policies = @(New-FirewallPolicy $script:CopyA 'Something else entirely')
        (Get-State).Current.policyStatus | Should -Be 'Policy is missing from this tenant'
    }
}
