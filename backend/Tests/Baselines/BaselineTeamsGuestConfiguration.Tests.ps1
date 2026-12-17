# The three Teams guest baselines are definition-only. Meeting and messaging fields are
# omitWhenBlank: 'Don't change' must neither grade nor write, while an explicit Off ($false)
# must survive pruning and reach the Set cmdlet.

BeforeAll {
    $script:RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $script:Definitions = @{}
    foreach ($Name in 'TeamsGuestCallingConfiguration', 'TeamsGuestMeetingConfiguration', 'TeamsGuestMessagingConfiguration') {
        $script:Definitions[$Name] = Get-Content (Join-Path $script:RepoRoot "Config/BaselineStandards/Teams Standards/$Name.json") -Raw | ConvertFrom-Json
    }

    $Ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public/Helpers/Invoke-CIPPBaselineStandard.ps1'), [ref]$null, [ref]$null)
    $Assign = $Ast.Find({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -eq '$Render' }, $true)
    $script:Render = [scriptblock]::Create($Assign.Right.Expression.Extent.Text.Trim('{', '}'))
    function Get-CIPPTextReplacement { param($TenantFilter, $Text, [switch]$EscapeForJson) $Text }
    . (Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public/Helpers/Expand-CIPPBaselineToken.ps1')
    function Invoke-Render { param($Name, $Template, $Variables) $Definition = $script:Definitions[$Name]; & $script:Render $Template $Variables }
}

Describe 'Teams guest baselines' {
    It '<Name> reads its own cache type and writes its own cmdlet with exactly its fields' -ForEach @(
        @{ Name = 'TeamsGuestCallingConfiguration'; Fields = @('AllowPrivateCalling') }
        @{ Name = 'TeamsGuestMeetingConfiguration'; Fields = @('AllowIPVideo', 'AllowMeetNow', 'AllowTranscription', 'LiveCaptionsEnabledType', 'ScreenSharingMode') }
        @{ Name = 'TeamsGuestMessagingConfiguration'; Fields = @('AllowGiphy', 'AllowImmersiveReader', 'AllowMemes', 'AllowStickers', 'AllowUserChat', 'AllowUserDeleteChat', 'AllowUserDeleteMessage', 'AllowUserEditMessage', 'GiphyRatingType', 'UsersCanDeleteBotMessages') }
    ) {
        $Definition = $script:Definitions[$Name]
        $Definition.read.cacheType | Should -Be "Cs$Name"
        $Definition.remediate.executor | Should -Be 'TeamsRequest'
        $Definition.remediate.cmdlets[0].cmdlet | Should -Be "Set-Cs$Name"
        foreach ($Section in $Definition.variables, $Definition.expected, $Definition.remediate.cmdlets[0].params) {
            @($Section.PSObject.Properties.Name | Sort-Object) | Should -Be $Fields
        }
        foreach ($Field in $Fields) {
            $Definition.expected.$Field | Should -Be "%$Field%"
            $Definition.remediate.cmdlets[0].params.$Field | Should -Be "%$Field%"
        }
    }

    It 'turns guest private calling off by default' {
        $Variable = $script:Definitions.TeamsGuestCallingConfiguration.variables.AllowPrivateCalling
        $Variable.type | Should -Be 'switch'
        $Variable.default | Should -BeFalse
        ($Variable.recommended ?? $Variable.default) | Should -BeFalse
        $Rendered = Invoke-Render 'TeamsGuestCallingConfiguration' $script:Definitions.TeamsGuestCallingConfiguration.remediate.cmdlets[0].params ([PSCustomObject]@{ AllowPrivateCalling = $false })
        $Rendered.AllowPrivateCalling | Should -BeFalse
        $Rendered.AllowPrivateCalling | Should -BeOfType [bool]
    }

    It '<Name> declares every field omitWhenBlank with a Don''t change option' -ForEach @(
        @{ Name = 'TeamsGuestMeetingConfiguration' }
        @{ Name = 'TeamsGuestMessagingConfiguration' }
    ) {
        foreach ($Variable in $script:Definitions[$Name].variables.PSObject.Properties) {
            $Variable.Value.omitWhenBlank | Should -BeTrue -Because $Variable.Name
            $Variable.Value.type | Should -Be 'autoComplete' -Because $Variable.Name
            @($Variable.Value.options.value) | Should -Contain '' -Because $Variable.Name
        }
    }

    It 'preselects only the agreed fields; the rest default to Don''t change' {
        $Preselected = @{}
        foreach ($Name in 'TeamsGuestMeetingConfiguration', 'TeamsGuestMessagingConfiguration') {
            foreach ($Variable in $script:Definitions[$Name].variables.PSObject.Properties) {
                # The editor seeds from recommended before default, so either one preselects.
                $Seed = $Variable.Value.recommended ?? $Variable.Value.default
                if ("$Seed" -ne '') { $Preselected[$Variable.Name] = $Seed }
            }
        }
        $Preselected.Keys | Sort-Object | Should -Be @('AllowMeetNow', 'ScreenSharingMode', 'UsersCanDeleteBotMessages')
        $Preselected.AllowMeetNow | Should -BeFalse
        $Preselected.ScreenSharingMode | Should -Be 'SingleApplication'
        $Preselected.UsersCanDeleteBotMessages | Should -BeFalse
        @($script:Definitions.TeamsGuestMeetingConfiguration.variables.ScreenSharingMode.options.value) | Should -Be @('', 'EntireScreen', 'SingleApplication', 'Disabled')
        @($script:Definitions.TeamsGuestMessagingConfiguration.variables.GiphyRatingType.options.value) | Should -Be @('', 'Strict', 'Moderate', 'NoRestriction')
    }

    It 'neither grades nor writes a field left on Don''t change, and keeps an explicit Off' {
        $Definition = $script:Definitions.TeamsGuestMessagingConfiguration
        $Variables = [PSCustomObject]@{ AllowUserChat = ''; AllowGiphy = $false; GiphyRatingType = 'Strict' }
        foreach ($Template in $Definition.expected, $Definition.remediate.cmdlets[0].params) {
            $Rendered = Invoke-Render 'TeamsGuestMessagingConfiguration' $Template $Variables
            @($Rendered.PSObject.Properties.Name) | Sort-Object | Should -Be @('AllowGiphy', 'GiphyRatingType')
            $Rendered.AllowGiphy | Should -BeOfType [bool]
            $Rendered.AllowGiphy | Should -BeFalse
            $Rendered.GiphyRatingType | Should -Be 'Strict'
        }
    }
}
