# OWAMailboxPolicySettings, ExoTransportSettings and CloudMessageRecall are single-file definitions: the REAL definitions
# run through the REAL engine and ExoRequest executor against mocked cache rows and New-ExoRequest.

BeforeAll {
    $script:RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    function Write-LogMessage { param($API, $tenant, $message, $Sev, $LogData) }
    function Set-CippBaselineRunContext { param($RunId) }
    function Update-CippQueueEntry { param($RowKey, $Status, $Name) }
    function Get-CippTable { param($tablename) @{} }
    function ConvertTo-CIPPODataFilterValue { param($Value, $Type) "$Value" }
    function Get-CIPPAzDataTableEntity { param($Filter) }
    function Remove-CIPPAzDataTableEntity { param($Entity, [switch]$Force) }
    function Add-CIPPBaselineHistoryEvent { param($TenantFilter, $Standard, $Mode, $TriggeredBy, $Outcome, $Detail, $RunId, $Remediated) }
    function Set-CIPPBaselineResult { param($Result, $Prior, $RunId, $Detail) }
    function Send-CIPPBaselineAlert { param($Result) }
    function New-CIPPDbRequest { param($TenantFilter, $Type, $Fields) }
    function Get-CIPPTextReplacement { param($TenantFilter, $Text, [switch]$EscapeForJson) $Text }
    function Get-CIPPTenantCapabilities { param($TenantFilter) }
    function Get-CIPPBaselineDefinition { param($Name) }
    function Wait-CIPPBaselineCacheReady { param($TenantFilter, $Definition, $RunId) $false }
    function New-ExoRequest { param($tenantid, $cmdlet, $cmdParams, $useSystemMailbox, [switch]$Compliance) }

    . (Join-Path $script:RepoRoot 'Modules/CIPPCore/Public/Get-CIPPIntuneCompareExclusions.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPCore/Public/Compare-CIPPIntuneObject.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public/Helpers/Get-CIPPBaselineCommand.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public/Helpers/Expand-CIPPBaselineToken.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public/Helpers/Invoke-CIPPBaselineStandard.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public/Executors/Invoke-CIPPBaselineExoRequest.ps1')

    $script:Tenant = 'contoso.onmicrosoft.com'
    $script:Definitions = @{}
    foreach ($Name in 'OWAMailboxPolicySettings', 'ExoTransportSettings', 'CloudMessageRecall') {
        $script:Definitions[$Name] = Get-Content (Join-Path $script:RepoRoot "Config/BaselineStandards/Exchange Standards/$Name.json") -Raw | ConvertFrom-Json
    }
    $script:Definitions['TeamsZAP'] = Get-Content (Join-Path $script:RepoRoot 'Config/BaselineStandards/Defender Standards/TeamsZAP.json') -Raw | ConvertFrom-Json

    function New-EngineItem {
        param($Standard, $Variables)
        @{
            TenantFilter = $script:Tenant; Standard = $Standard; BaseName = $Standard
            Variables = $Variables; Tiers = @(); AlertEnabled = $false; RemediateEnabled = $true
        }
    }
}

Describe 'Exchange ASD settings definitions' {
    BeforeEach {
        Mock Get-CIPPBaselineDefinition { $script:Definitions[$Name] }
        Mock Get-CIPPAzDataTableEntity { @() }
        Mock Set-CIPPBaselineResult { }
        Mock Add-CIPPBaselineHistoryEvent { }
        Mock Send-CIPPBaselineAlert { }
        Mock Write-LogMessage { }
        Mock New-ExoRequest { }
        Mock Get-CIPPTenantCapabilities { [PSCustomObject]@{ EXCHANGE_S_STANDARD = $true } }
    }

    It '<Name> grades and writes the same parameters, each from its own optional variable' -ForEach @(@{ Name = 'OWAMailboxPolicySettings' }, @{ Name = 'ExoTransportSettings' }) {
        $Definition = $script:Definitions[$Name]
        $Written = @($Definition.remediate.cmdlets[0].params.PSObject.Properties.Where({ $_.Name -ne 'Identity' }))
        ($Written.Name -join ',') | Should -Be (@($Definition.expected.PSObject.Properties.Name) -join ',')
        foreach ($Parameter in $Written) {
            $Variable = $Parameter.Value.Trim('%')
            $Definition.expected.($Parameter.Name) | Should -Be $Parameter.Value
            $Definition.variables.$Variable.omitWhenBlank | Should -BeTrue
            foreach ($Option in @($Definition.variables.$Variable.options).Where({ "$($_.value)" })) { $Option.value | Should -BeOfType [bool] }
        }
    }

    Context 'OWAMailboxPolicySettings' {
        BeforeEach {
            Mock New-CIPPDbRequest {
                [PSCustomObject]@{ Identity = 'Other'; IsDefault = $false; LinkedInEnabled = $false; JournalEnabled = $true } | ConvertTo-Json | ConvertFrom-Json
                [PSCustomObject]@{ Identity = 'Corporate-OWA'; IsDefault = $true; LinkedInEnabled = $true; JournalEnabled = $true; PlacesEnabled = $false } | ConvertTo-Json | ConvertFrom-Json
            }
        }

        It 'grades only configured settings on the default policy' {
            $Variables = [PSCustomObject]@{ linkedInEnabled = [PSCustomObject]@{ label = 'Off'; value = $false }; placesEnabled = $false; journalEnabled = [PSCustomObject]@{ label = 'Do not change'; value = '' } }
            $Result = Invoke-CIPPBaselineStandard -Item (New-EngineItem 'OWAMailboxPolicySettings' $Variables) -Mode 'compare'
            @($Result.ExpectedValue.PSObject.Properties.Name) | Should -Be @('LinkedInEnabled', 'PlacesEnabled')
            @($Result.Diff).Property | Should -Be @('LinkedInEnabled')
        }

        It 'writes only the configured settings, as booleans, to the default policy' {
            $Result = Invoke-CIPPBaselineStandard -Item (New-EngineItem 'OWAMailboxPolicySettings' ([PSCustomObject]@{ linkedInEnabled = $false; placesEnabled = $false })) -Mode 'run'
            $Result.Remediated | Should -BeTrue
            Should -Invoke New-ExoRequest -Times 1 -Exactly -ParameterFilter {
                $cmdlet -eq 'Set-OwaMailboxPolicy' -and $cmdParams.Keys.Count -eq 3 -and $cmdParams.Identity -ceq 'Corporate-OWA' -and
                $cmdParams.LinkedInEnabled -is [bool] -and $cmdParams.LinkedInEnabled -eq $false -and $cmdParams.PlacesEnabled -eq $false
            }
        }
    }

    Context 'ExoTransportSettings' {
        BeforeEach {
            Mock New-CIPPDbRequest { [PSCustomObject]@{ ReplyAllStormProtectionEnabled = $false; ReplyAllStormDetectionMinimumRecipients = 2500; ReplyAllStormDetectionMinimumReplies = 10; ReplyAllStormBlockDurationHours = 6; AllowLegacyTLSClients = $true } | ConvertTo-Json | ConvertFrom-Json }
        }

        It 'is compliant on matching thresholds saved as strings' {
            $Variables = [PSCustomObject]@{ replyAllStormDetectionMinimumRecipients = '2500'; replyAllStormBlockDurationHours = '6' }
            (Invoke-CIPPBaselineStandard -Item (New-EngineItem 'ExoTransportSettings' $Variables) -Mode 'compare').Compliant | Should -BeTrue
        }

        It 'writes integers and booleans and leaves blank thresholds out' {
            $Variables = [PSCustomObject]@{ replyAllStormProtectionEnabled = $true; replyAllStormDetectionMinimumReplies = '5'; replyAllStormBlockDurationHours = ''; allowLegacyTLSClients = $false }
            $Result = Invoke-CIPPBaselineStandard -Item (New-EngineItem 'ExoTransportSettings' $Variables) -Mode 'run'
            $Result.Remediated | Should -BeTrue
            Should -Invoke New-ExoRequest -Times 1 -Exactly -ParameterFilter {
                $cmdlet -eq 'Set-TransportConfig' -and $cmdParams.Keys.Count -eq 3 -and
                $cmdParams.ReplyAllStormProtectionEnabled -eq $true -and $cmdParams.AllowLegacyTLSClients -is [bool] -and $cmdParams.AllowLegacyTLSClients -eq $false -and
                $cmdParams.ReplyAllStormDetectionMinimumReplies -is [long] -and $cmdParams.ReplyAllStormDetectionMinimumReplies -eq 5
            }
        }
    }

    Context 'CloudMessageRecall' {
        BeforeEach {
            Mock New-CIPPDbRequest { [PSCustomObject]@{ MessageRecallEnabled = $true; RecallReadMessagesEnabled = $null; MessageRecallAlertRecipientsEnabled = $false; MessageRecallMaxRecallableAge = '365.00:00:00' } | ConvertTo-Json | ConvertFrom-Json }
        }

        It 'keeps grading only the recall switch when the new options are left on Do not change' {
            $Variables = [PSCustomObject]@{ enabled = $true; recallAlerts = [PSCustomObject]@{ label = 'Do not change'; value = '' } }
            $Result = Invoke-CIPPBaselineStandard -Item (New-EngineItem 'CloudMessageRecall' $Variables) -Mode 'run'
            @($Result.ExpectedValue.PSObject.Properties.Name) | Should -Be @('MessageRecallEnabled')
            $Result.Compliant | Should -BeTrue
            Should -Invoke New-ExoRequest -Times 0 -Exactly
        }

        It 'writes the recall options next to the recall switch' {
            $Variables = [PSCustomObject]@{ enabled = $true; recallReadMessages = $true; maxRecallableAge = [PSCustomObject]@{ label = '1 day'; value = '1.00:00:00' } }
            $Result = Invoke-CIPPBaselineStandard -Item (New-EngineItem 'CloudMessageRecall' $Variables) -Mode 'run'
            @($Result.Diff).Property | Sort-Object | Should -Be @('MessageRecallMaxRecallableAge', 'RecallReadMessagesEnabled')
            Should -Invoke New-ExoRequest -Times 1 -Exactly -ParameterFilter {
                $cmdlet -eq 'Set-OrganizationConfig' -and $cmdParams.Keys.Count -eq 3 -and $cmdParams.MessageRecallEnabled -eq $true -and
                $cmdParams.RecallReadMessagesEnabled -is [bool] -and $cmdParams.MessageRecallMaxRecallableAge -ceq '1.00:00:00'
            }
        }

        It 'maps each new option to its own Exchange property' {
            $Params = $script:Definitions['CloudMessageRecall'].remediate.cmdlets[0].params
            $Params.RecallReadMessagesEnabled | Should -Be '%recallReadMessages%'
            $Params.MessageRecallAlertRecipientsEnabled | Should -Be '%recallAlerts%'
            $Params.MessageRecallAlertRecipientsReadMessagesOnlyEnabled | Should -Be '%recallAlertsReadOnly%'
            $Params.MessageRecallMaxRecallableAge | Should -Be '%maxRecallableAge%'
            foreach ($Name in 'recallReadMessages', 'recallAlerts', 'recallAlertsReadOnly', 'maxRecallableAge') { $script:Definitions['CloudMessageRecall'].variables.$Name.omitWhenBlank | Should -BeTrue }
        }
    }

    Context 'TeamsZAP' {
        BeforeEach {
            Mock New-CIPPDbRequest { [PSCustomObject]@{ Name = 'Default Teams Protection Policy'; ZapEnabled = $true; MalwareQuarantineTag = 'AdminOnlyAccessPolicy'; HighConfidencePhishQuarantineTag = 'AdminOnlyAccessPolicy' } | ConvertTo-Json | ConvertFrom-Json }
            Mock Get-CIPPTenantCapabilities { [PSCustomObject]@{ EXCHANGE_S_STANDARD = $true; ATP_ENTERPRISE = $true } }
        }

        It 'grades only ZAP when the quarantine policies are left on Do not change' {
            $Result = Invoke-CIPPBaselineStandard -Item (New-EngineItem 'TeamsZAP' ([PSCustomObject]@{ malwareQuarantineTag = [PSCustomObject]@{ label = 'Do not change'; value = '' } })) -Mode 'run'
            @($Result.ExpectedValue.PSObject.Properties.Name) | Should -Be @('ZapEnabled')
            $Result.Compliant | Should -BeTrue
            Should -Invoke New-ExoRequest -Times 0 -Exactly
        }

        It 'writes a chosen or custom quarantine policy to its own parameter' {
            $Variables = [PSCustomObject]@{ malwareQuarantineTag = [PSCustomObject]@{ label = 'Teams quarantine'; value = 'Teams quarantine' } }
            $Result = Invoke-CIPPBaselineStandard -Item (New-EngineItem 'TeamsZAP' $Variables) -Mode 'run'
            @($Result.Diff).Property | Should -Be @('MalwareQuarantineTag')
            Should -Invoke New-ExoRequest -Times 1 -Exactly -ParameterFilter {
                $cmdlet -eq 'Set-TeamsProtectionPolicy' -and $cmdParams.Keys.Count -eq 3 -and $cmdParams.Identity -eq 'Default Teams Protection Policy' -and
                $cmdParams.ZapEnabled -eq $true -and $cmdParams.MalwareQuarantineTag -ceq 'Teams quarantine'
            }
        }
    }
}
