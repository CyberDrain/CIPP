BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    function Test-CIPPStandardLicense { [CmdletBinding()] param($StandardName, $TenantFilter, $Preset) $true }
    function New-GraphGetRequest { [CmdletBinding()] param($uri, $tenantid, $AsApp) }
    function New-GraphPostRequest { [CmdletBinding()] param($uri, $tenantid, $type, $body, $AsApp, $ContentType, $AddedHeaders) }
    function Get-CippTable { [CmdletBinding()] param($tablename) @{} }
    function Get-CIPPAzDataTableEntity { [CmdletBinding()] param($Filter) }
    function Set-CIPPStandardsCompareField { [CmdletBinding()] param($FieldName, $CurrentValue, $ExpectedValue, $TenantFilter) }
    function Write-LogMessage { [CmdletBinding()] param($API, $tenant, $message, $sev, $LogData) }
    function Get-NormalizedError { [CmdletBinding()] param($Message) $Message }
    function New-CIPPAssignmentFilter { [CmdletBinding()] param($FilterObject, $TenantFilter, $APIName, $ExecutingUser) }
    function Get-CIPPTextReplacement { [CmdletBinding()] param($TenantFilter, $Text, [switch]$EscapeForJson) $Text -replace '%tenantname%', 'Contoso' }
    . (Join-Path $RepoRoot 'Modules/CIPPStandards/Public/Standards/Invoke-CIPPStandardAssignmentFilterTemplate.ps1')
    $script:Tenant = 'contoso.onmicrosoft.com'
}

Describe 'Invoke-CIPPStandardAssignmentFilterTemplate report' {
    BeforeEach {
        Mock Set-CIPPStandardsCompareField { $script:Current = $CurrentValue | ConvertTo-Json -Compress -Depth 5; $script:Expected = $ExpectedValue | ConvertTo-Json -Compress -Depth 5 }
        Mock Write-LogMessage { }
        Mock New-GraphGetRequest { [pscustomobject]@{ id = '1'; displayName = 'Existing filter' } }
        Mock Get-CIPPAzDataTableEntity { [pscustomobject]@{ RowKey = 'tpl-1'; JSON = "{`"displayName`":`"$script:TemplateName`"}" } }
        $script:Settings = [pscustomobject]@{ assignmentFilterTemplate = [pscustomobject]@{ value = 'tpl-1' }; remediate = $false; report = $true }
    }

    It 'names the filter that is missing when the tenant has other filters' {
        $script:TemplateName = 'Wanted filter'
        Invoke-CIPPStandardAssignmentFilterTemplate -Tenant $script:Tenant -Settings $script:Settings
        $script:Current | Should -Be '{"MissingFilters":["Wanted filter"],"MissingTemplates":[]}'
        $script:Current | Should -Not -Be $script:Expected
    }

    It 'names every missing filter, with variables filled in' {
        Mock Get-CIPPAzDataTableEntity { '%tenantname% filter', 'Existing filter', 'Wanted filter' | ForEach-Object { [pscustomobject]@{ RowKey = 'tpl-1'; JSON = "{`"displayName`":`"$_`"}" } } }
        Invoke-CIPPStandardAssignmentFilterTemplate -Tenant $script:Tenant -Settings $script:Settings
        $script:Current | Should -Be '{"MissingFilters":["Contoso filter","Wanted filter"],"MissingTemplates":[]}'
    }

    It 'is compliant when the filter exists' {
        $script:TemplateName = 'Existing filter'
        Invoke-CIPPStandardAssignmentFilterTemplate -Tenant $script:Tenant -Settings $script:Settings
        $script:Current | Should -Be $script:Expected
    }

    It 'finds a filter that was created from a name with a variable' {
        $script:TemplateName = '%tenantname% filter'
        Mock New-GraphGetRequest { [pscustomobject]@{ id = '1'; displayName = 'Contoso filter' } }
        Invoke-CIPPStandardAssignmentFilterTemplate -Tenant $script:Tenant -Settings $script:Settings
        $script:Current | Should -Be $script:Expected
    }

    It 'reports a selected template that no longer exists' {
        $script:TemplateName = 'Existing filter'
        $script:Settings.assignmentFilterTemplate = @([pscustomobject]@{ value = 'tpl-1' }; [pscustomobject]@{ value = 'tpl-2'; label = 'Deleted template' })
        Invoke-CIPPStandardAssignmentFilterTemplate -Tenant $script:Tenant -Settings $script:Settings
        $script:Current | Should -Be '{"MissingFilters":[],"MissingTemplates":["Deleted template"]}'
    }

    It 'updates a filter with a variable in its name instead of creating it again, also when copies exist' {
        $script:TemplateName = '%tenantname% filter'
        $script:Settings.remediate = $true
        Mock New-GraphGetRequest { '1', '2' | ForEach-Object { [pscustomobject]@{ id = $_; displayName = 'Contoso filter'; description = 'old' } } }
        Mock New-GraphPostRequest { }
        Mock New-CIPPAssignmentFilter { [pscustomobject]@{ Success = $true } }
        Invoke-CIPPStandardAssignmentFilterTemplate -Tenant $script:Tenant -Settings $script:Settings
        Should -Invoke New-CIPPAssignmentFilter -Times 0 -Exactly
        Should -Invoke New-GraphPostRequest -Times 1 -Exactly -ParameterFilter { $type -eq 'PATCH' -and $uri -like '*/assignmentFilters/1' }
    }

    It 'reports a run that creates the filter as <Name>' -ForEach @(
        @{ Name = 'compliant when the create works'; Success = $true }
        @{ Name = 'non-compliant when the create is refused'; Success = $false }
    ) {
        $script:TemplateName = 'Wanted filter'
        $script:Settings.remediate = $true
        Mock New-CIPPAssignmentFilter { [pscustomobject]@{ Success = $Success; Message = 'x' } }
        Invoke-CIPPStandardAssignmentFilterTemplate -Tenant $script:Tenant -Settings $script:Settings
        Should -Invoke New-CIPPAssignmentFilter -Times 1 -Exactly
        ($script:Current -eq $script:Expected) | Should -Be $Success
    }
}
