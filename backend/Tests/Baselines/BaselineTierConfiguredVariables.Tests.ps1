# The stored inheritance tier shows what a tenant's variables resolve to. An override form must start from what the
# baseline configures, so a tier also keeps the fields that hold a %variable% as they were typed.

BeforeAll {
    $script:RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    function Write-LogMessage { param($API, $tenant, $message, $Sev, $LogData) }
    function Get-CippTable { param($tablename) @{} }
    function ConvertTo-CIPPODataFilterValue { param($Value, $Type) "$Value" }
    function Get-CIPPAzDataTableEntity { param($Filter) }
    function Remove-CIPPAzDataTableEntity { param($Entity, [switch]$Force) }
    function Add-CIPPBaselineHistoryEvent { param($TenantFilter, $Standard, $Mode, $TriggeredBy, $Outcome, $Detail, $RunId, $Remediated) }
    function Set-CIPPBaselineResult { param($Result, $Prior, $RunId, $Detail) }
    function Send-CIPPBaselineAlert { param($Result) }
    function Get-CIPPTextReplacement { param($TenantFilter, $Text, [switch]$EscapeForJson) }
    function Get-CIPPBaselineDefinition { param($Name) }
    function New-CIPPDbRequest { param($TenantFilter, $Type, $Fields) }
    function Wait-CIPPBaselineCacheReady { param($TenantFilter, $Definition, $RunId) $false }
    function Get-CippException { param($Exception) }
    function Get-CIPPBaselineTierProbeState { param($Item, $TenantFilter) }

    . (Join-Path $script:RepoRoot 'Modules/CIPPCore/Public/Get-CIPPIntuneCompareExclusions.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPCore/Public/Compare-CIPPIntuneObject.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public/Helpers/Get-CIPPBaselineCommand.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public/Helpers/Expand-CIPPBaselineToken.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public/Helpers/Invoke-CIPPBaselineStandard.ps1')

    $script:Variables = [PSCustomObject]@{
        Paths   = [PSCustomObject]@{ type = 'textField' }
        Note    = [PSCustomObject]@{ type = 'textField' }
        Enabled = [PSCustomObject]@{ type = 'switch' }
        Days    = [PSCustomObject]@{ type = 'number' }
        Names   = [PSCustomObject]@{ type = 'autoComplete'; multiple = $true }
        Id      = [PSCustomObject]@{ type = 'textField' }
    }
    $script:Prepared = [PSCustomObject]@{ name = 'TierProbe'; label = 'Tier probe'; requiredCapabilities = @(); variables = $script:Variables; prepare = 'Get-CIPPBaselineTierProbeState' }
    $script:Declarative = [PSCustomObject]@{
        name      = 'TierProbe'
        label     = 'Tier probe'
        requiredCapabilities = @()
        variables = $script:Variables
        expected  = [PSCustomObject]@{ paths = '%Paths%'; enabled = '%Enabled%' }
        read      = [PSCustomObject]@{ cacheType = 'Organization' }
    }

    $script:Configured = [ordered]@{
        Paths   = 'C:\Shared,%defenderpaths%'
        Note    = '100% sure'
        Enabled = '%flag%'
        Days    = '%days%'
        Names   = @(@{ label = '%domains%'; value = '%domains%' }, @{ label = 'b.com'; value = 'b.com' })
        Id      = '%tenantid%'
    }
    $script:Posture = @{ assignedTo = 'AllTenants'; remediateEnabled = $false; alertEnabled = $true; alertOnRemediate = $false }

    # Durable: the queue hands over hashtables, the item and its tier each with their own copy.
    # InProcess: Get-CIPPBaselineWorkItems hands the item and its tier one and the same object.
    function New-TierItem($Shape, $Configured) {
        $Json = ConvertTo-Json -Depth 10 -Compress -InputObject $Configured
        $Item = @{ TenantFilter = 'contoso.onmicrosoft.com'; Standard = 'TierProbe'; BaseName = 'TierProbe'; AlertEnabled = $false; RemediateEnabled = $false }
        if ($Shape -eq 'Durable') {
            $Item.Variables = $Json | ConvertFrom-Json -AsHashtable
            $Item.Tiers = @(($script:Posture + @{ templateName = 'Silver'; effective = $true; variables = ($Json | ConvertFrom-Json -AsHashtable) }))
        } else {
            $Shared = $Json | ConvertFrom-Json
            $Item.Variables = $Shared
            $Item.Tiers = @([PSCustomObject]($script:Posture + @{ templateName = 'Silver'; effective = $true; variables = $Shared }))
        }
        $Item
    }
}

Describe 'Engine: the stored tier keeps variables as configured' {
    BeforeEach {
        $script:Definition = $script:Prepared
        Mock Get-CIPPBaselineDefinition { $script:Definition }
        Mock Get-CIPPAzDataTableEntity { @() }
        Mock Set-CIPPBaselineResult {}
        Mock Write-LogMessage {}
        Mock Get-CIPPTextReplacement {
            $Text.Replace('%defenderpaths%', 'D:\LOB').Replace('%flag%', 'true').Replace('%days%', '30').Replace('%domains%', 'a.com').Replace('%tenantid%', 'tid')
        }
        Mock Get-CIPPBaselineTierProbeState { @{ Expected = [PSCustomObject]@{ enabled = $true }; Current = [PSCustomObject]@{ enabled = $true } } }
        Mock New-CIPPDbRequest { [PSCustomObject]@{ paths = 'C:\Shared,D:\LOB'; enabled = $true } }
    }

    It 'keeps each %variable% field as typed beside the resolved value (<Shape>)' -ForEach @(
        @{ Shape = 'Durable' }
        @{ Shape = 'InProcess' }
    ) {
        $Tier = (Invoke-CIPPBaselineStandard -Item (New-TierItem $Shape $script:Configured) -Mode 'compare').Inheritance[0]

        $Tier.configured.Paths | Should -BeExactly 'C:\Shared,%defenderpaths%'
        $Tier.configured.Enabled | Should -BeExactly '%flag%'
        $Tier.configured.Days | Should -BeExactly '%days%'
        @($Tier.configured.Names | ForEach-Object { $_.value ?? $_ }) | Should -Be @('%domains%', 'b.com')
        $Tier.configured.Id | Should -BeExactly '%tenantid%'
        @($Tier.configured.Keys) | Should -Not -Contain 'Note'

        $Tier.value.Paths | Should -BeExactly 'C:\Shared,D:\LOB'
        $Tier.value.Enabled | Should -BeTrue
        $Tier.value.Days | Should -Be 30
        @($Tier.value.Names | ForEach-Object { $_.value ?? $_ }) | Should -Be @('a.com', 'b.com')
        $Tier.value.Id | Should -BeExactly 'tid'
    }

    It 'keeps them for a standard whose tier shows the rendered expected value (<Shape>)' -ForEach @(
        @{ Shape = 'Durable' }
        @{ Shape = 'InProcess' }
    ) {
        $script:Definition = $script:Declarative

        $Tier = (Invoke-CIPPBaselineStandard -Item (New-TierItem $Shape $script:Configured) -Mode 'compare').Inheritance[0]

        $Tier.configured.Paths | Should -BeExactly 'C:\Shared,%defenderpaths%'
        $Tier.configured.Enabled | Should -BeExactly '%flag%'
        $Tier.value.paths | Should -BeExactly 'C:\Shared,D:\LOB'
        $Tier.value.enabled | Should -BeTrue
    }

    It 'keeps each tier its own settings when an override sits over a baseline' {
        $Item = New-TierItem 'InProcess' @{ Paths = 'C:\Override,%defenderpaths%' }
        $Item.Tiers = @(
            [PSCustomObject]($script:Posture + @{ templateName = 'Silver'; effective = $false; variables = [PSCustomObject]@{ Paths = '%defenderpaths%' } })
            [PSCustomObject]($script:Posture + @{ templateName = 'Tenant Override'; effective = $true; variables = $Item.Variables })
        )

        $Tiers = @((Invoke-CIPPBaselineStandard -Item $Item -Mode 'compare').Inheritance)

        $Tiers.configured.Paths | Should -Be @('%defenderpaths%', 'C:\Override,%defenderpaths%')
        $Tiers.value.Paths | Should -Be @('D:\LOB', 'C:\Override,D:\LOB')
    }

    It 'adds nothing to a tier without a %variable% (<Shape>)' -ForEach @(
        @{ Shape = 'Durable' }
        @{ Shape = 'InProcess' }
    ) {
        $Plain = [ordered]@{ Paths = 'C:\Shared'; Note = '50% of 100%'; Enabled = $true; Days = '30'; Names = @('a.com') }

        $Tier = (Invoke-CIPPBaselineStandard -Item (New-TierItem $Shape $Plain) -Mode 'compare').Inheritance[0]

        $Tier.PSObject.Properties.Name | Should -Be @('templateName', 'assignedTo', 'value', 'remediateEnabled', 'alertEnabled', 'alertOnRemediate', 'effective')
    }

    It 'keeps every setting of a read.rows standard, whose expected value names none (<Shape>)' -ForEach @(
        @{ Shape = 'Durable' }
        @{ Shape = 'InProcess' }
    ) {
        $script:Definition = Get-Content (Join-Path $script:RepoRoot 'Config/BaselineStandards/Exchange Standards/MailboxComposeSettings.json') -Raw | ConvertFrom-Json
        $script:Definition.requiredCapabilities = @()
        $Settings = [ordered]@{ MailSendUndoInterval = '5'; AlwaysShowFrom = $true; DefaultFormat = 'PlainText' }

        $Tier = (Invoke-CIPPBaselineStandard -Item (New-TierItem $Shape $Settings) -Mode 'compare').Inheritance[0]

        $Tier.configured.MailSendUndoInterval | Should -BeExactly '5'
        $Tier.configured.AlwaysShowFrom | Should -BeTrue
        $Tier.configured.DefaultFormat | Should -BeExactly 'PlainText'
        $Tier.value.offenders | Should -HaveCount 0
    }

    It 'survives the row serialisation the alignment page reads' {
        $Tier = (Invoke-CIPPBaselineStandard -Item (New-TierItem 'Durable' @{ Names = @('%domains%') }) -Mode 'compare').Inheritance[0]

        ConvertTo-Json -Compress -Depth 100 -InputObject $Tier.configured | Should -BeExactly '{"Names":["%domains%"]}'
    }
}
