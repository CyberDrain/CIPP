# Runs the IntuneTemplate prepare hook with the real policy matcher: a same-named policy for another
# platform must read as missing, not as drift.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    function Get-CippTable { param($tablename) @{} }
    function Get-CIPPAzDataTableEntity { param($Filter) $script:TemplateRow }
    function Repair-CIPPIntuneTemplateNesting { param($Template, $Table) $Template }
    function Get-CIPPIntuneTemplateType { param($Type, $RawJson) $Type }
    function Get-CIPPTextReplacement { param($TenantFilter, $Text, [switch]$EscapeForJson) $Text }
    function Get-CIPPIntunePolicyName { param($TemplateType, $RawJSON, $DisplayName) ($RawJSON | ConvertFrom-Json).name }
    function Select-CIPPIntuneAvailableSetting { param($Policy, $TenantFilter) $Policy }
    function New-CIPPDbRequest { param($TenantFilter, $Type) $script:Cached }

    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Tools/Get-CIPPLevenshteinDistance.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Tools/Find-CIPPFuzzyPolicyMatch.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/ConvertTo-CIPPODataFilterValue.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPBaselines/Public/PrepareHooks/Get-CIPPBaselineIntuneTemplateState.ps1')

    function New-CatalogPolicy([string]$Platforms, [string]$TemplateId) {
        [PSCustomObject]@{
            name              = 'Test AV'
            description       = ''
            platforms         = $Platforms
            technologies      = 'mdm'
            templateReference = [PSCustomObject]@{ templateId = $TemplateId }
            settings          = @()
        }
    }
}

Describe 'Get-CIPPBaselineIntuneTemplateState (same-named catalog policies)' {
    It '<Name>' -ForEach @(
        @{ Name = 'reports the policy missing when only a macOS policy from another template has the name'; Platforms = 'macOS'; LiveTemplate = 'mac-av_1'; Template = 'win-av_1'; Missing = $true }
        @{ Name = 'reports the policy missing when neither has a template and the live one is for macOS'; Platforms = 'macOS'; LiveTemplate = ''; Template = ''; Missing = $true }
        @{ Name = 'reports the policy missing when the live one was built from another template'; Platforms = 'windows10'; LiveTemplate = 'win-asr_1'; Template = 'win-av_1'; Missing = $true }
        @{ Name = 'reports the policy missing when only the live one was built from a template'; Platforms = 'windows10'; LiveTemplate = 'win-av_1'; Template = ''; Missing = $true }
        @{ Name = 'compares a policy without a template on the same platform'; Platforms = 'windows10'; LiveTemplate = ''; Template = ''; Missing = $false }
        @{ Name = 'compares a policy built from an older version of the template'; Platforms = 'windows10'; LiveTemplate = 'win-av_1'; Template = 'win-av_2'; Missing = $false }
    ) {
        $script:Cached = @(New-CatalogPolicy $Platforms $LiveTemplate)
        $RawJson = New-CatalogPolicy 'windows10' $Template | ConvertTo-Json -Depth 10 -Compress
        $script:TemplateRow = [PSCustomObject]@{ RowKey = 't1'; JSON = (@{ Displayname = 'Test AV'; Type = 'Catalog'; RAWJson = $RawJson } | ConvertTo-Json) }

        $State = Get-CIPPBaselineIntuneTemplateState -Item ([PSCustomObject]@{ Variables = @{ intuneTemplate = 't1' } }) -TenantFilter 'contoso.onmicrosoft.com'

        if ($Missing) {
            $State.Current.policyStatus | Should -Be 'Policy is missing from this tenant'
        } else {
            $State.Current.name | Should -Be 'Test AV'
        }
    }
}
