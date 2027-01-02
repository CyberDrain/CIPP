BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    function New-ExoRequest { [CmdletBinding()] param($tenantid, $cmdlet, $cmdParams, $Select, $useSystemMailbox, [switch]$Compliance) }
    function Get-CippTable { [CmdletBinding()] param($tablename) @{} }
    function Get-CIPPAzDataTableEntity { [CmdletBinding()] param($Filter) }
    function Set-CIPPStandardsCompareField { [CmdletBinding()] param($FieldName, $CurrentValue, $ExpectedValue, $TenantFilter) }
    function Write-StandardsAlert { [CmdletBinding()] param($object, $tenant, $standardName, $standardId, $message) }
    function Write-LogMessage { [CmdletBinding()] param($API, $tenant, $message, $sev, $LogData) }
    function Get-CippException { [CmdletBinding()] param($Exception) @{ NormalizedError = $Exception.Exception.Message } }
    function Set-CIPPSensitivityLabel { [CmdletBinding()] param($TenantFilter, $Template, $APIName) }
    . (Join-Path $RepoRoot 'Modules/CIPPStandards/Public/Standards/Invoke-CIPPStandardSensitivityLabelTemplate.ps1')
    $script:Tenant = 'contoso.onmicrosoft.com'
}

Describe 'Invoke-CIPPStandardSensitivityLabelTemplate report and alert' {
    BeforeEach {
        Mock Set-CIPPStandardsCompareField { $script:Current = $CurrentValue | ConvertTo-Json -Compress -Depth 5; $script:Expected = $ExpectedValue | ConvertTo-Json -Compress -Depth 5 }
        Mock Write-StandardsAlert { }
        Mock Write-LogMessage { }
        Mock Get-CIPPAzDataTableEntity { [pscustomobject]@{ RowKey = 'tpl-1'; JSON = '{"Name":"General"}' } }
        $script:Settings = [pscustomobject]@{ sensitivityLabelTemplate = @([pscustomobject]@{ value = 'tpl-1' }); remediate = $false; alert = $true; report = $true }
    }

    It 'reports a label as <Name>' -ForEach @(
        @{ Name = 'deployed when Purview returns it'; Labels = @('General'); Compliant = $true }
        @{ Name = 'missing when Purview returns no labels'; Labels = @(); Compliant = $false }
    ) {
        Mock New-ExoRequest { $Labels | ForEach-Object { [pscustomobject]@{ Name = $_; DisplayName = $_ } } }
        Invoke-CIPPStandardSensitivityLabelTemplate -Tenant $script:Tenant -Settings $script:Settings
        ($script:Current -eq $script:Expected) | Should -Be $Compliant
        Should -Invoke Write-StandardsAlert -Times ([int](-not $Compliant)) -Exactly
    }

    It 'reports and alerts on a deleted template when <Left> selected template is left' -ForEach @(@{ Left = 'another' }; @{ Left = 'no' }) {
        $script:Settings.sensitivityLabelTemplate = @([pscustomobject]@{ value = 'tpl-2'; label = 'Deleted template' }; if ($Left -eq 'another') { [pscustomobject]@{ value = 'tpl-1' } })
        if ($Left -eq 'no') { Mock Get-CIPPAzDataTableEntity { } }
        Mock New-ExoRequest { [pscustomobject]@{ Name = 'General'; DisplayName = 'General' } }
        Invoke-CIPPStandardSensitivityLabelTemplate -Tenant $script:Tenant -Settings $script:Settings
        ($script:Current | ConvertFrom-Json).MissingTemplates | Should -Be 'Deleted template'
        $script:Current | Should -Not -Be $script:Expected
        Should -Invoke Write-StandardsAlert -Times 1 -Exactly -ParameterFilter { $message -like '*: Deleted template (template no longer exists in CIPP)' }
    }

    It 'keeps the last result and sends no alert when Purview cannot be read' {
        Mock New-ExoRequest { throw 'HTTP 503' }
        Invoke-CIPPStandardSensitivityLabelTemplate -Tenant $script:Tenant -Settings $script:Settings
        Should -Invoke Set-CIPPStandardsCompareField -Times 0 -Exactly
        Should -Invoke Write-StandardsAlert -Times 0 -Exactly
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Error' -and $message -like '*HTTP 503*' }
    }
}
