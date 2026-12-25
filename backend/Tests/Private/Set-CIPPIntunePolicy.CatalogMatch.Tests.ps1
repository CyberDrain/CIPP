# Runs Set-CIPPIntunePolicy with the real policy matcher: a same-named policy of another platform
# or template must not be edited.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    function New-GraphGETRequest { [CmdletBinding()] param($uri, $tenantid, $AsApp, $ComplexFilter) }
    function New-GraphPOSTRequest { [CmdletBinding()] param($uri, $tenantid, $type, $body, $AddedHeaders, $ApprovalAssignParams) }
    function Write-LogMessage { [CmdletBinding()] param($message, $tenant, $API, $tenantId, $headers, $user, $sev, $Sev2, $LogData) }
    function Get-CippException { [CmdletBinding()] param($Exception) }
    function Get-CIPPTextReplacement { [CmdletBinding()] param([string]$TenantFilter, $Text, [switch]$EscapeForJson) }
    function Get-CIPPIntunePolicyName { [CmdletBinding()] param($TemplateType, $RawJSON, $DisplayName) }
    function Resolve-CIPPIntuneTargetedMobileApps { [CmdletBinding()] param($PolicyFile, $TenantFilter, $Headers, $APIName) }
    function Select-CIPPIntuneAvailableSetting { [CmdletBinding()] param($Policy, [string]$TenantFilter, [switch]$ThrowOnMissingRequired) }

    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Tools/Get-CIPPLevenshteinDistance.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Tools/Find-CIPPFuzzyPolicyMatch.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Set-CIPPIntunePolicy.ps1')

    function New-CatalogPolicy([string]$Id, [string]$Platforms, [string]$TemplateId, [string]$LastModified = '2026-01-01') {
        [PSCustomObject]@{
            id                   = $Id
            name                 = 'Test AV'
            platforms            = $Platforms
            technologies         = 'mdm'
            templateReference    = [PSCustomObject]@{ templateId = $TemplateId }
            settings             = @()
            lastModifiedDateTime = $LastModified
        }
    }
}

Describe 'Set-CIPPIntunePolicy -TemplateType Catalog (same-named policies)' {
    BeforeEach {
        Mock Write-LogMessage { }
        Mock Get-CIPPTextReplacement { $Text }
        Mock Get-CIPPIntunePolicyName { 'Test AV' }
        Mock Select-CIPPIntuneAvailableSetting { $Policy }
        Mock Get-CippException { [PSCustomObject]@{ NormalizedError = $Exception.Exception.Message } }
        Mock New-GraphPOSTRequest { [PSCustomObject]@{ id = 'new' } }
        Mock New-GraphGETRequest { $script:Existing }
    }

    It 'sends <Method> when <Name>' -ForEach @(
        @{ Name = 'the existing policy is a macOS policy from another template'; Method = 'POST'; Platforms = 'macOS'; LiveTemplate = 'mac-av_1'; Template = 'win-av_1' }
        @{ Name = 'neither has a template and the existing policy is for macOS'; Method = 'POST'; Platforms = 'macOS'; LiveTemplate = ''; Template = '' }
        @{ Name = 'neither has a template and the platform is the same'; Method = 'PUT'; Platforms = 'windows10'; LiveTemplate = ''; Template = '' }
        @{ Name = 'the existing policy uses an older version of the template'; Method = 'PUT'; Platforms = 'windows10'; LiveTemplate = 'win-av_1'; Template = 'win-av_2' }
    ) {
        $script:Existing = @(New-CatalogPolicy 'existing' $Platforms $LiveTemplate)
        $RawJSON = New-CatalogPolicy 'template' 'windows10' $Template | ConvertTo-Json -Depth 10

        $null = Set-CIPPIntunePolicy -TemplateType 'Catalog' -DisplayName 'Test AV' -RawJSON $RawJSON -TenantFilter 'contoso.onmicrosoft.com'

        Should -Invoke New-GraphPOSTRequest -Times 1 -Exactly
        Should -Invoke New-GraphPOSTRequest -Times 1 -Exactly -ParameterFilter { $type -eq $Method }
    }

    It 'edits the <Expected> policy when same-platform policies share the name and the template has templateId "<Template>"' -ForEach @(
        @{ Template = 'win-av_1'; Expected = 'right' }
        @{ Template = ''; Expected = 'plain' }
    ) {
        $script:Existing = @(
            New-CatalogPolicy 'right' 'windows10' 'win-av_1' '2026-01-01'
            New-CatalogPolicy 'plain' 'windows10' '' '2026-01-02'
            New-CatalogPolicy 'other' 'windows10' 'win-asr_1' '2026-06-01'
        )
        $RawJSON = New-CatalogPolicy 'template' 'windows10' $Template | ConvertTo-Json -Depth 10

        $null = Set-CIPPIntunePolicy -TemplateType 'Catalog' -DisplayName 'Test AV' -RawJSON $RawJSON -TenantFilter 'contoso.onmicrosoft.com'

        Should -Invoke New-GraphPOSTRequest -Times 1 -Exactly
        Should -Invoke New-GraphPOSTRequest -Times 1 -Exactly -ParameterFilter { $type -eq 'PUT' -and $uri -like "*/configurationPolicies/$Expected" }
    }
}

Describe 'Set-CIPPIntunePolicy -TemplateType AppConfiguration (same-named policies)' {
    BeforeEach {
        Mock Write-LogMessage { }
        Mock Get-CIPPTextReplacement { $Text }
        Mock Get-CIPPIntunePolicyName { 'Mail' }
        Mock Resolve-CIPPIntuneTargetedMobileApps { }
        Mock Get-CippException { [PSCustomObject]@{ NormalizedError = $Exception.Exception.Message } }
        Mock New-GraphPOSTRequest { [PSCustomObject]@{ id = 'new' } }
    }

    It 'sends <Method> when the existing policy is <Live>' -ForEach @(
        @{ Live = 'androidManagedStoreAppConfiguration'; Method = 'POST'; Path = '*/mobileAppConfigurations' }
        @{ Live = 'iosMobileAppConfiguration'; Method = 'PATCH'; Path = '*/mobileAppConfigurations/existing' }
    ) {
        $LiveType = "#microsoft.graph.$Live"
        Mock New-GraphGETRequest { [PSCustomObject]@{ '@odata.type' = $LiveType; id = 'existing'; displayName = 'Mail' } }
        $RawJSON = @{ '@odata.type' = '#microsoft.graph.iosMobileAppConfiguration'; displayName = 'Mail' } | ConvertTo-Json

        $null = Set-CIPPIntunePolicy -TemplateType 'AppConfiguration' -DisplayName 'Mail' -RawJSON $RawJSON -TenantFilter 'contoso.onmicrosoft.com'

        Should -Invoke New-GraphPOSTRequest -Times 1 -Exactly
        Should -Invoke New-GraphPOSTRequest -Times 1 -Exactly -ParameterFilter { $type -eq $Method -and $uri -like $Path }
    }
}
