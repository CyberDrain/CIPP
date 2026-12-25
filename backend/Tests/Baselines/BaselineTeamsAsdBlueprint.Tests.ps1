# Teams baselines and options from ASD's Blueprint for Secure Cloud. All are definition-only on the
# TeamsRequest executor. Options added to existing baselines must start on Don't change with no
# recommended value, so saved baselines keep grading and writing exactly what they did before.

BeforeAll {
    $script:RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $script:Definitions = @{}
    foreach ($File in Get-ChildItem (Join-Path $script:RepoRoot 'Config/BaselineStandards/Teams Standards') -Filter '*.json') {
        $script:Definitions[$File.BaseName] = Get-Content $File.FullName -Raw | ConvertFrom-Json
    }

    $Ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public/Helpers/Invoke-CIPPBaselineStandard.ps1'), [ref]$null, [ref]$null)
    $Assign = $Ast.Find({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -eq '$Render' }, $true)
    $script:Render = [scriptblock]::Create($Assign.Right.Expression.Extent.Text.Trim('{', '}'))
    function Get-CIPPTextReplacement { param($TenantFilter, $Text, [switch]$EscapeForJson) $Text }
    . (Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public/Helpers/Expand-CIPPBaselineToken.ps1')
    function Invoke-Render { param($Name, $Template, $Variables) $Definition = $script:Definitions[$Name]; & $script:Render $Template $Variables }
}

Describe 'Teams ASD Blueprint baselines' {
    It '<Name> reads <Cache>, writes <Cmdlet> and carries exactly its fields' -ForEach @(
        @{ Name = 'TeamsChannelsPolicy'; Cache = 'CsTeamsChannelsPolicy'; Cmdlet = 'Set-CsTeamsChannelsPolicy'; Fields = @('AllowChannelSharingToExternalUser', 'AllowPrivateChannelCreation', 'AllowSharedChannelCreation', 'AllowUserToParticipateInExternalSharedChannel', 'EnablePrivateTeamDiscovery') }
        @{ Name = 'TeamsMeetingConfiguration'; Cache = 'CsTeamsMeetingConfiguration'; Cmdlet = 'Set-CsTeamsMeetingConfiguration'; Fields = @('DisableAnonymousJoin', 'DisableAppInteractionForAnonymousUsers') }
        @{ Name = 'TeamsEnhancedEncryptionPolicy'; Cache = 'CsTeamsEnhancedEncryptionPolicy'; Cmdlet = 'Set-CsTeamsEnhancedEncryptionPolicy'; Fields = @('CallingEndtoEndEncryptionEnabledType', 'MeetingEndToEndEncryption') }
        @{ Name = 'TeamsOnlineVoicemailPolicy'; Cache = 'CsOnlineVoicemailPolicy'; Cmdlet = 'Set-CsOnlineVoicemailPolicy'; Fields = @('EnableTranscription', 'ShareData') }
        @{ Name = 'TeamsClientConfiguration'; Cache = 'CsTeamsClientConfiguration'; Cmdlet = 'Set-CsTeamsClientConfiguration'; Fields = @('AllowScopedPeopleSearchandAccess', 'ResourceAccountContentAccess') }
    ) {
        $Definition = $script:Definitions[$Name]
        $Definition.read.cacheType | Should -Be $Cache
        $Definition.remediate.executor | Should -Be 'TeamsRequest'
        $Definition.remediate.cmdlets.Count | Should -Be 1
        $Definition.remediate.cmdlets[0].cmdlet | Should -Be $Cmdlet
        foreach ($Section in $Definition.variables, $Definition.expected, $Definition.remediate.cmdlets[0].params) {
            @($Section.PSObject.Properties.Name | Sort-Object) | Should -Be $Fields
        }
        foreach ($Field in $Fields) {
            $Definition.expected.$Field | Should -Be "%$Field%"
            $Definition.remediate.cmdlets[0].params.$Field | Should -Be "%$Field%"
            $Definition.variables.$Field.omitWhenBlank | Should -BeTrue -Because $Field
            $Definition.variables.$Field.options[0].value | Should -Be '' -Because $Field
        }
    }

    It 'preselects the ASD values the new baselines exist for, and leaves the rest on Don''t change' {
        $Preselected = @{}
        foreach ($Name in 'TeamsChannelsPolicy', 'TeamsMeetingConfiguration', 'TeamsEnhancedEncryptionPolicy', 'TeamsOnlineVoicemailPolicy', 'TeamsClientConfiguration') {
            foreach ($Variable in $script:Definitions[$Name].variables.PSObject.Properties) {
                $Seed = $Variable.Value.recommended ?? $Variable.Value.default
                if ("$Seed" -ne '') { $Preselected["$Name.$($Variable.Name)"] = $Seed }
            }
        }
        $Preselected.Keys | Sort-Object | Should -Be @(
            'TeamsChannelsPolicy.AllowChannelSharingToExternalUser'
            'TeamsChannelsPolicy.AllowUserToParticipateInExternalSharedChannel'
            'TeamsChannelsPolicy.EnablePrivateTeamDiscovery'
            'TeamsClientConfiguration.ResourceAccountContentAccess'
            'TeamsEnhancedEncryptionPolicy.CallingEndtoEndEncryptionEnabledType'
            'TeamsMeetingConfiguration.DisableAnonymousJoin'
            'TeamsOnlineVoicemailPolicy.EnableTranscription'
            'TeamsOnlineVoicemailPolicy.ShareData'
        )
        foreach ($Key in 'TeamsChannelsPolicy.AllowChannelSharingToExternalUser', 'TeamsChannelsPolicy.AllowUserToParticipateInExternalSharedChannel', 'TeamsChannelsPolicy.EnablePrivateTeamDiscovery', 'TeamsOnlineVoicemailPolicy.EnableTranscription') {
            $Preselected[$Key] | Should -BeExactly $false -Because $Key
        }
        $Preselected['TeamsMeetingConfiguration.DisableAnonymousJoin'] | Should -BeExactly $true
        $Preselected['TeamsClientConfiguration.ResourceAccountContentAccess'] | Should -Be 'NoAccess'
        $Preselected['TeamsEnhancedEncryptionPolicy.CallingEndtoEndEncryptionEnabledType'] | Should -Be 'DisabledUserOverride'
        $Preselected['TeamsOnlineVoicemailPolicy.ShareData'] | Should -Be 'Deny'
    }

    It 'adds <Fields.Count> options to <Name> that start on Don''t change with no recommended value' -ForEach @(
        @{ Name = 'TeamsMessagingPolicy'; Fields = @('AllowGiphy', 'GiphyRatingType', 'AllowMemes', 'AllowStickers', 'AllowUrlPreviews', 'AllowUserTranslation', 'AllowSmartReply', 'ChatPermissionRole', 'AllowFullChatPermissionUserToDeleteAnyMessage') }
        @{ Name = 'TeamsGlobalMeetingPolicy'; Fields = @('ContentSharingInExternalMeetings', 'AllowWatermarkForCameraVideo', 'AllowWatermarkForScreenSharing', 'DetectSensitiveContentDuringScreenSharing', 'WatermarkForAnonymousUsers', 'UsersCanAdmitFromLobby') }
        @{ Name = 'TeamsGlobalCallingPolicy'; Fields = @('AllowWebPSTNCalling') }
        @{ Name = 'TeamsEmailIntegration'; Fields = @('RestrictedSenderList') }
    ) {
        $Definition = $script:Definitions[$Name]
        foreach ($Field in $Fields) {
            $Variable = $Definition.variables.$Field
            $Variable | Should -Not -BeNullOrEmpty -Because $Field
            $Variable.omitWhenBlank | Should -BeTrue -Because $Field
            $Variable.PSObject.Properties['recommended'] | Should -BeNullOrEmpty -Because "$Field would seed saved baselines in the editor"
            "$($Variable.default)" | Should -Be '' -Because $Field
            $Definition.expected.$Field | Should -Be "%$Field%"
            $Definition.remediate.cmdlets[0].params.$Field | Should -Be "%$Field%"
        }
    }

    # Value lists confirmed against the Teams ConfigAPI's validation errors on a live tenant.
    It 'offers exactly the values Teams accepts for <Name>.<Field>' -ForEach @(
        @{ Name = 'TeamsGlobalMeetingPolicy'; Field = 'ContentSharingInExternalMeetings'; Values = @('', 'EnabledForTrustedOrgs', 'EnabledForAnyone', 'Disabled') }
        @{ Name = 'TeamsGlobalMeetingPolicy'; Field = 'WatermarkForAnonymousUsers'; Values = @('', 'JoinWithAudioOnly', 'WatermarkWithDisplayName') }
        @{ Name = 'TeamsGlobalMeetingPolicy'; Field = 'UsersCanAdmitFromLobby'; Values = @('', 'OrganizersAndPresentersOnly', 'OrganizerAndCoOrganizersOnly') }
        @{ Name = 'TeamsMessagingPolicy'; Field = 'GiphyRatingType'; Values = @('', 'Strict', 'Moderate', 'NoRestriction') }
        @{ Name = 'TeamsMessagingPolicy'; Field = 'ChatPermissionRole'; Values = @('', 'Restricted', 'Limited', 'Full') }
        @{ Name = 'TeamsOnlineVoicemailPolicy'; Field = 'ShareData'; Values = @('', 'Deny', 'Defer') }
        @{ Name = 'TeamsEnhancedEncryptionPolicy'; Field = 'CallingEndtoEndEncryptionEnabledType'; Values = @('', 'DisabledUserOverride', 'Disabled') }
        @{ Name = 'TeamsClientConfiguration'; Field = 'ResourceAccountContentAccess'; Values = @('', 'NoAccess', 'PartialAccess', 'FullAccess') }
    ) {
        @($script:Definitions[$Name].variables.$Field.options.value) | Should -Be $Values
    }

    It '<Name> neither grades nor writes the new options when an existing saved baseline has none of them' -ForEach @(
        @{ Name = 'TeamsMessagingPolicy'; Saved = [PSCustomObject]@{ AllowOwnerDeleteMessage = $false; AllowUserDeleteMessage = $true; AllowUserEditMessage = $true; AllowUserDeleteChat = $true; ReadReceiptsEnabledType = 'UserPreference'; CreateCustomEmojis = $true; DeleteCustomEmojis = $false; AllowSecurityEndUserReporting = $true; AllowCommunicationComplianceEndUserReporting = $true } }
        @{ Name = 'TeamsGlobalCallingPolicy'; Saved = [PSCustomObject]@{ AllowCloudRecordingForCalls = $false } }
        @{ Name = 'TeamsEmailIntegration'; Saved = [PSCustomObject]@{ AllowEmailIntoChannel = $false } }
    ) {
        $Definition = $script:Definitions[$Name]
        foreach ($Template in $Definition.expected, $Definition.remediate.cmdlets[0].params) {
            $Rendered = Invoke-Render $Name $Template $Saved
            @($Rendered.PSObject.Properties.Name | Sort-Object) | Should -Be @($Saved.PSObject.Properties.Name | Sort-Object)
        }
    }

    It 'keeps an explicit Off and drops Don''t change on the new options' {
        $Variables = [PSCustomObject]@{ AllowChannelSharingToExternalUser = $false; AllowUserToParticipateInExternalSharedChannel = $false; EnablePrivateTeamDiscovery = $false; AllowPrivateChannelCreation = ''; AllowSharedChannelCreation = $true }
        foreach ($Template in $script:Definitions.TeamsChannelsPolicy.expected, $script:Definitions.TeamsChannelsPolicy.remediate.cmdlets[0].params) {
            $Rendered = Invoke-Render 'TeamsChannelsPolicy' $Template $Variables
            @($Rendered.PSObject.Properties.Name | Sort-Object) | Should -Be @('AllowChannelSharingToExternalUser', 'AllowSharedChannelCreation', 'AllowUserToParticipateInExternalSharedChannel', 'EnablePrivateTeamDiscovery')
            $Rendered.AllowChannelSharingToExternalUser | Should -BeOfType [bool]
            $Rendered.AllowChannelSharingToExternalUser | Should -BeFalse
            $Rendered.AllowSharedChannelCreation | Should -BeTrue
        }
        $Rendered = Invoke-Render 'TeamsEmailIntegration' $script:Definitions.TeamsEmailIntegration.remediate.cmdlets[0].params ([PSCustomObject]@{ AllowEmailIntoChannel = $true; RestrictedSenderList = 'contoso.com;contoso.com.au' })
        $Rendered.AllowEmailIntoChannel | Should -BeTrue
        $Rendered.RestrictedSenderList | Should -Be 'contoso.com;contoso.com.au'
    }

    It 'tags <Name> with its Blueprint page' -ForEach @(
        @{ Name = 'TeamsChannelsPolicy'; Page = 'teams/setting-and-policies/global-settings/teams-and-channels/teams' }
        @{ Name = 'TeamsClientConfiguration'; Page = 'teams/setting-and-policies/global-settings/teams-and-channels/teams' }
        @{ Name = 'TeamsEmailIntegration'; Page = 'teams/setting-and-policies/global-settings/teams-and-channels/teams' }
        @{ Name = 'TeamsMeetingConfiguration'; Page = 'teams/setting-and-policies/global-settings/meetings-and-events/meetings' }
        @{ Name = 'TeamsGlobalMeetingPolicy'; Page = 'teams/setting-and-policies/global-settings/meetings-and-events/meetings' }
        @{ Name = 'TeamsEnhancedEncryptionPolicy'; Page = 'teams/setting-and-policies/global-settings/enhanced-encryption/enhanced-encryption' }
        @{ Name = 'TeamsOnlineVoicemailPolicy'; Page = 'teams/setting-and-policies/global-settings/voice/voicemail' }
        @{ Name = 'TeamsGlobalCallingPolicy'; Page = 'teams/setting-and-policies/global-settings/voice/calling' }
        @{ Name = 'TeamsMessagingPolicy'; Page = 'teams/setting-and-policies/global-settings/messaging/messaging' }
    ) {
        @($script:Definitions[$Name].tag) | Should -Contain "ASD Blueprint ($Page)"
    }

    It 'registers and schedules <_> so baselines can collect it on a miss' -ForEach @('CsTeamsChannelsPolicy', 'CsTeamsMeetingConfiguration', 'CsTeamsEnhancedEncryptionPolicy', 'CsOnlineVoicemailPolicy') {
        foreach ($Registry in 'Config/CIPPDBCacheTypes.json', '../frontend/src/data/CIPPDBCacheTypes.json') {
            @((Get-Content (Join-Path $script:RepoRoot $Registry) -Raw | ConvertFrom-Json).type) | Should -Contain $_ -Because $Registry
        }
        Get-Content (Join-Path $script:RepoRoot 'Modules/CIPPCore/Public/Get-CIPPDBCacheSchedule.ps1') -Raw | Should -Match "'$_'"
        Test-Path (Join-Path $script:RepoRoot "Modules/CIPPDB/Public/DBCache/Set-CIPPDBCache$_.ps1") | Should -BeTrue
    }
}
