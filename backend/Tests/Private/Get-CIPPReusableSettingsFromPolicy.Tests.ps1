BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    function New-GraphGETRequest { param($Uri, $tenantid) }
    function Get-CippTable { param($tablename) @{} }
    function Get-CIPPAzDataTableEntity { param($Filter) }
    function Add-CIPPAzDataTableEntity { param($Entity, [switch]$Force) }
    function Write-LogMessage { param($headers, $API, $message, $Sev) }
    function Test-CippTemplateWriteAccess { $true }
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Remove-CIPPReusableSettingMetadata.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Get-CIPPReusableSettingsFromPolicy.ps1')

    $script:SettingId = '11111111-1111-4111-8111-111111111111'
    $script:PolicyJson = @{ settings = @(@{ '@odata.type' = '#microsoft.graph.deviceManagementConfigurationReferenceSettingValue'; value = $script:SettingId }) } | ConvertTo-Json -Depth 10
}

Describe 'Get-CIPPReusableSettingsFromPolicy' {
    BeforeEach {
        # Like Graph: the setting's contents come back only when settingInstance is selected.
        Mock New-GraphGETRequest {
            $Setting = [ordered]@{ id = $script:SettingId; displayName = 'Remote hosts' }
            if ($Uri -like '*settingInstance*') { $Setting.settingInstance = @{ settingDefinitionId = 'def-1' } }
            [pscustomobject]$Setting
        }
        Mock Add-CIPPAzDataTableEntity { }
    }

    It 'stores the contents of a new reusable setting template' {
        Mock Get-CIPPAzDataTableEntity { }
        $null = Get-CIPPReusableSettingsFromPolicy -PolicyJson $script:PolicyJson -Tenant 'contoso.onmicrosoft.com'
        Should -Invoke Add-CIPPAzDataTableEntity -Times 1 -Exactly -ParameterFilter { ($Entity.JSON | ConvertFrom-Json).RawJSON -like '*"settingDefinitionId":"def-1"*' }
    }

    It 'fills in a template that was stored without its contents' {
        Mock Get-CIPPAzDataTableEntity { [pscustomobject]@{ RowKey = 'tpl-1'; DisplayName = 'Remote hosts'; RawJSON = '{"displayName":"Remote hosts"}' } }
        $Result = Get-CIPPReusableSettingsFromPolicy -PolicyJson $script:PolicyJson -Tenant 'contoso.onmicrosoft.com'
        Should -Invoke Add-CIPPAzDataTableEntity -Times 1 -Exactly -ParameterFilter { $Entity.RowKey -eq 'tpl-1' -and $Entity.RawJSON -like '*"settingDefinitionId":"def-1"*' }
        $Result.ReusableSettings[0].templateId | Should -Be 'tpl-1'
    }

    It 'does not change a shared template for a caller who may not' {
        Mock Test-CippTemplateWriteAccess { $false }
        Mock Get-CIPPAzDataTableEntity { [pscustomobject]@{ RowKey = 'tpl-1'; DisplayName = 'Remote hosts'; RawJSON = '{"displayName":"Remote hosts"}' } }
        $Result = Get-CIPPReusableSettingsFromPolicy -PolicyJson $script:PolicyJson -Tenant 'contoso.onmicrosoft.com'
        Should -Invoke Add-CIPPAzDataTableEntity -Times 0 -Exactly
        $Result.ReusableSettings[0].templateId | Should -Be 'tpl-1'
    }

    It 'leaves a template that already has its contents' {
        Mock Get-CIPPAzDataTableEntity { [pscustomobject]@{ RowKey = 'tpl-1'; DisplayName = 'Remote hosts'; RawJSON = '{"displayName":"Remote hosts","settingInstance":{"settingDefinitionId":"edited"}}' } }
        $null = Get-CIPPReusableSettingsFromPolicy -PolicyJson $script:PolicyJson -Tenant 'contoso.onmicrosoft.com'
        Should -Invoke Add-CIPPAzDataTableEntity -Times 0 -Exactly
    }
}
