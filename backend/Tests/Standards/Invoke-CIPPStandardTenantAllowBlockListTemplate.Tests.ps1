BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    function Test-CIPPStandardLicense { [CmdletBinding()] param($StandardName, $TenantFilter, $Preset) $true }
    function New-ExoRequest { [CmdletBinding()] param($tenantid, $cmdlet, $cmdParams, $Select, $useSystemMailbox, [switch]$Compliance) }
    function Get-CippTable { [CmdletBinding()] param($tablename) @{} }
    function Get-CIPPAzDataTableEntity { [CmdletBinding()] param($Filter) }
    function Set-CIPPStandardsCompareField { [CmdletBinding()] param($FieldName, $CurrentValue, $ExpectedValue, $TenantFilter) }
    function Write-StandardsAlert { [CmdletBinding()] param($object, $tenant, $standardName, $standardId, $message) }
    function Write-LogMessage { [CmdletBinding()] param($API, $tenant, $message, $sev, $LogData) }
    function Get-NormalizedError { [CmdletBinding()] param($Message) $Message }
    . (Join-Path $RepoRoot 'Modules/CIPPStandards/Public/Standards/Invoke-CIPPStandardTenantAllowBlockListTemplate.ps1')
    $script:Tenant = 'contoso.onmicrosoft.com'
}

Describe 'Invoke-CIPPStandardTenantAllowBlockListTemplate report and alert' {
    BeforeEach {
        Mock Set-CIPPStandardsCompareField { $script:Current = $CurrentValue | ConvertTo-Json -Compress -Depth 5; $script:Expected = $ExpectedValue | ConvertTo-Json -Compress -Depth 5 }
        Mock Write-StandardsAlert { }
        Mock Write-LogMessage { }
        Mock Get-CIPPAzDataTableEntity { }
        Mock Get-CIPPAzDataTableEntity { [pscustomobject]@{ JSON = '{"templateName":"Kept","entries":"bad.example","listType":"Sender","listMethod":"Block"}' } } -ParameterFilter { $Filter -like "*'tpl-kept'" }
        Mock New-ExoRequest { [pscustomobject]@{ Value = 'bad.example' } }
        $script:Kept = [pscustomobject]@{ label = 'Kept'; value = 'tpl-kept' }
        $script:Deleted = [pscustomobject]@{ label = 'Deleted'; value = 'tpl-gone' }
        $script:Settings = [pscustomobject]@{ TenantAllowBlockListTemplate = @($script:Kept); remediate = $false; alert = $true; report = $true }
    }

    It 'is compliant when the template exists and its entries are present' {
        Invoke-CIPPStandardTenantAllowBlockListTemplate -Tenant $script:Tenant -Settings $script:Settings
        $script:Current | Should -Be $script:Expected
        Should -Invoke Write-StandardsAlert -Times 0 -Exactly
    }

    It 'names a deleted template in the report and the alert (<Name>)' -ForEach @(
        @{ Name = 'only template'; WithKept = $false }
        @{ Name = 'next to one that exists'; WithKept = $true }
    ) {
        $script:Settings.TenantAllowBlockListTemplate = if ($WithKept) { @($script:Kept, $script:Deleted) } else { $script:Deleted }
        Invoke-CIPPStandardTenantAllowBlockListTemplate -Tenant $script:Tenant -Settings $script:Settings
        $script:Current | Should -Be '"Deleted - Template no longer exists in CIPP"'
        $script:Current | Should -Not -Be $script:Expected
        Should -Invoke Write-StandardsAlert -Times 1 -Exactly -ParameterFilter { $message -like '*Deleted (template no longer exists in CIPP)*' }
    }

    It 'keeps the last result and sends no alert when Exchange cannot be read' {
        Mock New-ExoRequest { throw 'HTTP 503' }
        Invoke-CIPPStandardTenantAllowBlockListTemplate -Tenant $script:Tenant -Settings $script:Settings
        Should -Invoke Set-CIPPStandardsCompareField -Times 0 -Exactly
        Should -Invoke Write-StandardsAlert -Times 0 -Exactly
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Error' -and $message -like '*HTTP 503*' }
    }
}
