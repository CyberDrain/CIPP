BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    function New-ExoRequest { [CmdletBinding()] param($tenantid, $cmdlet, $cmdParams, $Select, $useSystemMailbox, [switch]$Compliance) }
    function Get-CippTable { [CmdletBinding()] param($tablename) @{} }
    function Get-CIPPAzDataTableEntity { [CmdletBinding()] param($Filter) }
    function Set-CIPPStandardsCompareField { [CmdletBinding()] param($FieldName, $CurrentValue, $ExpectedValue, $TenantFilter) }
    function Write-StandardsAlert { [CmdletBinding()] param($object, $tenant, $standardName, $standardId, $message) }
    function Write-LogMessage { [CmdletBinding()] param($API, $tenant, $message, $sev, $LogData) }
    function Get-CippException { [CmdletBinding()] param($Exception) @{ NormalizedError = $Exception.Exception.Message } }
    function Set-CIPPSensitiveInfoType { [CmdletBinding()] param($TenantFilter, $Template, $APIName) }
    # The rule pack XML stands in for its own comparable form, so a changed pack reads as drift.
    function New-CIPPSitRulePackXml { param($Name, $Description, $Pattern, $Confidence, $PatternsProximity, $Locale, $PublisherName) "$Name=$Pattern" }
    function ConvertTo-CIPPSitComparable { param($Xml) $Parts = "$Xml" -split '='; @{ $Parts[0] = @{ patterns = $Parts[1] } } }
    function ConvertTo-CIPPComparableString { param($Value) "$Value" }
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Compare-CIPPSensitiveInfoType.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPStandards/Public/Standards/Invoke-CIPPStandardSensitiveInfoTypeTemplate.ps1')
    $script:Tenant = 'contoso.onmicrosoft.com'
}

Describe 'Invoke-CIPPStandardSensitiveInfoTypeTemplate report and alert' {
    BeforeEach {
        Mock Set-CIPPStandardsCompareField { $script:Current = $CurrentValue | ConvertTo-Json -Compress -Depth 5; $script:Expected = $ExpectedValue | ConvertTo-Json -Compress -Depth 5 }
        Mock Write-StandardsAlert { }
        Mock Write-LogMessage { }
        Mock Set-CIPPSensitiveInfoType { 'Created' }
        Mock Get-CIPPAzDataTableEntity { [pscustomobject]@{ RowKey = 'tpl-1'; JSON = '{"Name":"A","Pattern":"1"}' }; [pscustomobject]@{ JSON = '{"Name":"B","Pattern":"2"}' } }
        $script:Sits = 'A', 'B'
        $script:Packs = @{ A = 'A=1'; B = 'B=2' }
        Mock New-ExoRequest { $script:Sits | ForEach-Object { [pscustomobject]@{ Name = $_; RulePackId = $_; Publisher = 'CIPP' } } } -ParameterFilter { $cmdlet -eq 'Get-DlpSensitiveInformationType' }
        Mock New-ExoRequest { [pscustomobject]@{ ClassificationRuleCollectionXml = $script:Packs[$cmdParams.Identity] } } -ParameterFilter { $cmdlet -eq 'Get-DlpSensitiveInformationTypeRulePackage' }
        $script:Settings = [pscustomobject]@{ sensitiveInfoTypeTemplate = @([pscustomobject]@{ value = 'tpl-1' }); remediate = $false; alert = $true; report = $true }
    }

    It 'is compliant when both types are in sync' {
        Invoke-CIPPStandardSensitiveInfoTypeTemplate -Tenant $script:Tenant -Settings $script:Settings
        $script:Current | Should -Be $script:Expected
        Should -Invoke Write-StandardsAlert -Times 0 -Exactly
    }

    It 'reports and alerts on a deleted template when <Left> selected template is left' -ForEach @(@{ Left = 'another' }; @{ Left = 'no' }) {
        $script:Settings.sensitiveInfoTypeTemplate = @([pscustomobject]@{ value = 'tpl-2'; label = 'Deleted template' }; if ($Left -eq 'another') { [pscustomobject]@{ value = 'tpl-1' } })
        if ($Left -eq 'no') { Mock Get-CIPPAzDataTableEntity { } }
        Invoke-CIPPStandardSensitiveInfoTypeTemplate -Tenant $script:Tenant -Settings $script:Settings
        ($script:Current | ConvertFrom-Json).MissingTemplates | Should -Be 'Deleted template'
        $script:Current | Should -Not -Be $script:Expected
        Should -Invoke Write-StandardsAlert -Times 1 -Exactly -ParameterFilter { $message -like '*: Deleted template (template no longer exists in CIPP)' }
    }

    It 'still reports a type that is really missing' {
        $script:Sits = @('A')
        Invoke-CIPPStandardSensitiveInfoTypeTemplate -Tenant $script:Tenant -Settings $script:Settings
        $script:Current | Should -BeLike '*"Missing"*'
        Should -Invoke Write-StandardsAlert -Times 1 -Exactly -ParameterFilter { $message -like '*B: Missing' }
    }

    It 'does not alert, report or redeploy when <_> fails' -ForEach 'Get-DlpSensitiveInformationType', 'Get-DlpSensitiveInformationTypeRulePackage' {
        $Failing = $_
        Mock New-ExoRequest { throw 'HTTP 503' } -ParameterFilter { $cmdlet -eq $Failing }
        $script:Settings.remediate = $true
        Invoke-CIPPStandardSensitiveInfoTypeTemplate -Tenant $script:Tenant -Settings $script:Settings
        Should -Invoke Set-CIPPSensitiveInfoType -Times 0 -Exactly
        Should -Invoke Set-CIPPStandardsCompareField -Times 0 -Exactly
        Should -Invoke Write-StandardsAlert -Times 0 -Exactly
        Should -Invoke Write-LogMessage -Times 2 -Exactly -ParameterFilter { $sev -eq 'Error' -and $message -like '*HTTP 503*' }
        Should -Invoke Write-LogMessage -Times 0 -Exactly -ParameterFilter { $message -like 'All selected*' }
    }

    It 'does not alert or report when the check after a successful deploy fails' {
        Mock Get-CIPPAzDataTableEntity { [pscustomobject]@{ RowKey = 'tpl-1'; JSON = '{"Name":"A","Pattern":"1"}' } }
        $script:Packs.A = 'A=changed'
        Mock Set-CIPPSensitiveInfoType { $script:Packs = $null; 'Updated' }
        Mock New-ExoRequest { throw 'HTTP 503' } -ParameterFilter { $null -eq $script:Packs }
        $script:Settings.remediate = $true
        Invoke-CIPPStandardSensitiveInfoTypeTemplate -Tenant $script:Tenant -Settings $script:Settings
        Should -Invoke Set-CIPPSensitiveInfoType -Times 1 -Exactly
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Error' -and $message -like '*HTTP 503*' }
        Should -Invoke Write-StandardsAlert -Times 0 -Exactly
        Should -Invoke Set-CIPPStandardsCompareField -Times 0 -Exactly
    }

    It 'still alerts on drift it could confirm when another type cannot be read' {
        $script:Packs.A = 'A=changed'
        Mock New-ExoRequest { throw 'HTTP 503' } -ParameterFilter { $cmdlet -eq 'Get-DlpSensitiveInformationTypeRulePackage' -and $cmdParams.Identity -eq 'B' }
        Invoke-CIPPStandardSensitiveInfoTypeTemplate -Tenant $script:Tenant -Settings $script:Settings
        Should -Invoke Write-StandardsAlert -Times 1 -Exactly -ParameterFilter { $message -like '*A: drift*' -and $message -notlike '*B*' }
        Should -Invoke Set-CIPPStandardsCompareField -Times 0 -Exactly
    }
}
