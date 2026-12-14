# OWAFeedbackSurveys is a single-file definition: the REAL definition runs through the REAL
# engine and the REAL ExoRequest executor against mocked OwaMailboxPolicy cache rows and a
# mocked New-ExoRequest.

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
    function Set-CIPPDBCacheOwaMailboxPolicy { param($TenantFilter) }
    function New-ExoRequest { param($tenantid, $cmdlet, $cmdParams, $useSystemMailbox, [switch]$Compliance) }

    . (Join-Path $script:RepoRoot 'Modules/CIPPCore/Public/Get-CIPPIntuneCompareExclusions.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPCore/Public/Compare-CIPPIntuneObject.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public/Helpers/Get-CIPPBaselineCommand.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public/Helpers/Expand-CIPPBaselineToken.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public/Helpers/Invoke-CIPPBaselineStandard.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public/Executors/Invoke-CIPPBaselineExoRequest.ps1')

    $script:Tenant = 'contoso.onmicrosoft.com'
    $script:Definition = Get-Content (Join-Path $script:RepoRoot 'Config/BaselineStandards/Exchange Standards/OWAFeedbackSurveys.json') -Raw | ConvertFrom-Json

    function New-EngineItem {
        param($Variables)
        @{
            TenantFilter = $script:Tenant; Standard = 'OWAFeedbackSurveys'; BaseName = 'OWAFeedbackSurveys'
            Variables = $Variables; Tiers = @(); AlertEnabled = $false; RemediateEnabled = $true
        }
    }
    function New-CachedPolicy {
        param([string]$Identity = 'OwaMailboxPolicy-Default', [bool]$IsDefault = $true, [bool]$Feedback = $true, [bool]$Nps = $true, [bool]$Satisfaction = $true)
        [PSCustomObject]@{
            Identity            = $Identity
            IsDefault           = $IsDefault
            FeedbackEnabled     = $Feedback
            NpsSurveysEnabled   = $Nps
            SatisfactionEnabled = $Satisfaction
            UserVoiceEnabled    = $true
        } | ConvertTo-Json | ConvertFrom-Json
    }
}

Describe 'OWAFeedbackSurveys definition' {
    BeforeEach {
        Mock Get-CIPPBaselineDefinition { $script:Definition }
        Mock Get-CIPPAzDataTableEntity { @() }
        Mock Set-CIPPBaselineResult { }
        Mock Add-CIPPBaselineHistoryEvent { }
        Mock Send-CIPPBaselineAlert { }
        Mock Write-LogMessage { }
        Mock New-ExoRequest { }
        Mock Get-CIPPTenantCapabilities { [PSCustomObject]@{ EXCHANGE_S_STANDARD = $true } }
    }

    Context 'grading' {
        It 'expects all three surveys off when no switch is configured' {
            Mock New-CIPPDbRequest { New-CachedPolicy }
            $Result = Invoke-CIPPBaselineStandard -Item (New-EngineItem ([PSCustomObject]@{})) -Mode 'compare'
            $Result.Compliant | Should -BeFalse
            $Result.ExpectedValue.FeedbackEnabled | Should -BeExactly $false
            $Result.ExpectedValue.NpsSurveysEnabled | Should -BeExactly $false
            $Result.ExpectedValue.SatisfactionEnabled | Should -BeExactly $false
            @($Result.Diff).Property | Sort-Object | Should -Be @('FeedbackEnabled', 'NpsSurveysEnabled', 'SatisfactionEnabled')
        }

        It 'is compliant when all three surveys are already off' {
            Mock New-CIPPDbRequest { New-CachedPolicy -Feedback $false -Nps $false -Satisfaction $false }
            (Invoke-CIPPBaselineStandard -Item (New-EngineItem ([PSCustomObject]@{})) -Mode 'compare').Compliant | Should -BeTrue
        }

        It 'maps the <Switch> switch to <Property> and to no other property' -ForEach @(
            @{ Switch = 'feedbackEnabled'; Property = 'FeedbackEnabled' }
            @{ Switch = 'npsSurveysEnabled'; Property = 'NpsSurveysEnabled' }
            @{ Switch = 'satisfactionEnabled'; Property = 'SatisfactionEnabled' }
        ) {
            # Tenant has every survey off; allowing one survey must drift on exactly that one.
            Mock New-CIPPDbRequest { New-CachedPolicy -Feedback $false -Nps $false -Satisfaction $false }
            $Result = Invoke-CIPPBaselineStandard -Item (New-EngineItem ([PSCustomObject]@{ $Switch = $true })) -Mode 'compare'
            $Result.ExpectedValue.$Property | Should -BeExactly $true
            @($Result.Diff).Property | Should -Be @($Property)
        }

        It 'grades the policy marked as default, not the one named OwaMailboxPolicy-Default' {
            Mock New-CIPPDbRequest {
                New-CachedPolicy -IsDefault $false -Feedback $false -Nps $false -Satisfaction $false
                New-CachedPolicy -Identity 'Corporate-OWA' -IsDefault $true
            }
            $Result = Invoke-CIPPBaselineStandard -Item (New-EngineItem ([PSCustomObject]@{})) -Mode 'compare'
            $Result.Compliant | Should -BeFalse
            $Result.CurrentValue.FeedbackEnabled | Should -BeExactly $true
        }

        It 'reports No Data rather than drift when the OwaMailboxPolicy cache is empty' {
            Mock New-CIPPDbRequest { @() }
            $Result = Invoke-CIPPBaselineStandard -Item (New-EngineItem ([PSCustomObject]@{})) -Mode 'compare'
            $Result.Compliant | Should -BeFalse
            $Result.Outcome | Should -Not -Be 'Drift'
        }
    }

    Context 'remediation' {
        It 'writes each switch to its own parameter as a Boolean, on the default policy' {
            Mock New-CIPPDbRequest { New-CachedPolicy }
            $Variables = [PSCustomObject]@{ feedbackEnabled = $false; npsSurveysEnabled = $true; satisfactionEnabled = $false }
            $Result = Invoke-CIPPBaselineStandard -Item (New-EngineItem $Variables) -Mode 'run'
            $Result.Remediated | Should -BeTrue
            Should -Invoke New-ExoRequest -Times 1 -Exactly -ParameterFilter {
                $tenantid -eq $script:Tenant -and $cmdlet -eq 'Set-OwaMailboxPolicy' -and $useSystemMailbox -eq $true -and
                $cmdParams.Keys.Count -eq 4 -and
                $cmdParams.Identity -ceq 'OwaMailboxPolicy-Default' -and
                $cmdParams.FeedbackEnabled -is [bool] -and $cmdParams.FeedbackEnabled -eq $false -and
                $cmdParams.NpsSurveysEnabled -is [bool] -and $cmdParams.NpsSurveysEnabled -eq $true -and
                $cmdParams.SatisfactionEnabled -is [bool] -and $cmdParams.SatisfactionEnabled -eq $false
            }
        }

        It 'writes to the policy marked as default when it has another name' {
            Mock New-CIPPDbRequest {
                New-CachedPolicy -IsDefault $false
                New-CachedPolicy -Identity 'Corporate-OWA' -IsDefault $true
            }
            $null = Invoke-CIPPBaselineStandard -Item (New-EngineItem ([PSCustomObject]@{})) -Mode 'run'
            Should -Invoke New-ExoRequest -Times 1 -Exactly -ParameterFilter { $cmdParams.Identity -ceq 'Corporate-OWA' }
        }

        It 'does not write when the tenant already complies' {
            Mock New-CIPPDbRequest { New-CachedPolicy -Feedback $false -Nps $false -Satisfaction $false }
            $null = Invoke-CIPPBaselineStandard -Item (New-EngineItem ([PSCustomObject]@{})) -Mode 'run'
            Should -Invoke New-ExoRequest -Times 0 -Exactly
        }
    }
}
