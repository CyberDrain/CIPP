# Safe Documents needs the SAFEDOCS service plan, which Defender for Office 365 does not include: a tenant
# without it is neither graded on EnableSafeDocs / AllowSafeDocsOpen nor sent them.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $Baselines = Join-Path $RepoRoot 'Modules/CIPPBaselines/Public'

    function New-CIPPDbRequest { param($TenantFilter, $Type) }
    function Get-CIPPTenantCapabilities { param($TenantFilter) }
    function New-ExoRequest { param($tenantid, $cmdlet, $cmdParams, $useSystemMailbox, [switch]$Compliance) }
    function Write-LogMessage { param($API, $tenant, $message, $Sev, $LogData) }
    function Get-CippTable { param($tablename) @{} }
    function ConvertTo-CIPPODataFilterValue { param($Value, $Type) "$Value" }
    function Get-CIPPAzDataTableEntity { param($Filter) }
    function Remove-CIPPAzDataTableEntity { param($Entity, [switch]$Force) }
    function Add-CIPPBaselineHistoryEvent { param($TenantFilter, $Standard, $Mode, $TriggeredBy, $Outcome, $Detail, $RunId, $Remediated) }
    function Set-CIPPBaselineResult { param($Result, $Prior, $RunId, $Detail) }
    function Send-CIPPBaselineAlert { param($Result) }
    function Get-CIPPTextReplacement { param($TenantFilter, $Text, [switch]$EscapeForJson) $Text }
    function Get-CIPPBaselineDefinition { param($Name) }
    function Get-CippException { param($Exception) }

    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Get-CIPPIntuneCompareExclusions.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Compare-CIPPIntuneObject.ps1')
    . (Join-Path $Baselines 'Helpers/Get-CIPPBaselineCommand.ps1')
    . (Join-Path $Baselines 'Helpers/Expand-CIPPBaselineToken.ps1')
    . (Join-Path $Baselines 'Helpers/Invoke-CIPPBaselineStandard.ps1')
    . (Join-Path $Baselines 'PrepareHooks/Get-CIPPBaselineAtpPolicyForO365State.ps1')
    . (Join-Path $Baselines 'Executors/Invoke-CIPPBaselineExoRequest.ps1')
    . (Join-Path $Baselines 'Executors/Invoke-CIPPBaselineAtpPolicyForO365.ps1')
    $script:Definition = Get-Content (Join-Path $RepoRoot 'Config/BaselineStandards/Defender Standards/AtpPolicyForO365.json') -Raw | ConvertFrom-Json

    function Invoke-AtpStandard {
        param([string[]]$Plans, $Cached, [switch]$Remediate)
        $script:Capabilities = [PSCustomObject]@{ SHAREPOINTSTANDARD = $true }
        foreach ($Plan in $Plans) { $script:Capabilities | Add-Member -NotePropertyName $Plan -NotePropertyValue $true }
        $script:Cached = $Cached
        $Item = @{ TenantFilter = 'contoso.com'; Standard = 'AtpPolicyForO365'; BaseName = 'AtpPolicyForO365'; Variables = $null; Tiers = @(); RemediateEnabled = [bool]$Remediate }
        Invoke-CIPPBaselineStandard -Item $Item -Mode 'run'
    }
}

Describe 'AtpPolicyForO365 baseline Safe Documents licensing' {
    BeforeEach {
        $script:Sent = [System.Collections.Generic.List[object]]::new()
        Mock Get-CIPPBaselineDefinition { $script:Definition }
        Mock Get-CIPPTenantCapabilities { $script:Capabilities }
        Mock New-CIPPDbRequest { $script:Cached }
        Mock New-ExoRequest { $script:Sent.Add($cmdParams) }
    }

    It 'does not grade Safe Documents without SAFEDOCS' {
        $Result = Invoke-AtpStandard -Plans 'ATP_ENTERPRISE' -Cached ([PSCustomObject]@{ EnableATPForSPOTeamsODB = $true; EnableSafeDocs = $false; AllowSafeDocsOpen = $true })

        $Result.Outcome | Should -Be 'Compliant'
        $Result.ExpectedValue.PSObject.Properties.Name | Should -BeExactly 'EnableATPForSPOTeamsODB'
        $Result.CurrentValue.PSObject.Properties.Name | Should -BeExactly 'EnableATPForSPOTeamsODB'
    }

    It 'still writes Defender for SharePoint, and nothing about Safe Documents, without SAFEDOCS' {
        $Result = Invoke-AtpStandard -Plans 'ATP_ENTERPRISE' -Cached ([PSCustomObject]@{ EnableATPForSPOTeamsODB = $false; EnableSafeDocs = $false; AllowSafeDocsOpen = $false }) -Remediate

        $Result.Outcome | Should -Be 'Remediated'
        $script:Sent.Count | Should -Be 1
        $script:Sent[0].Keys | Should -BeExactly 'EnableATPForSPOTeamsODB'
        $script:Sent[0].EnableATPForSPOTeamsODB | Should -BeTrue
    }

    It 'leaves Safe Documents out of the write when nothing is cached' {
        $null = Invoke-AtpStandard -Plans 'ATP_ENTERPRISE' -Cached $null -Remediate

        $script:Sent.Count | Should -Be 1
        $script:Sent[0].Keys | Should -BeExactly 'EnableATPForSPOTeamsODB'
    }

    It 'grades and writes all three settings with SAFEDOCS' {
        $Result = Invoke-AtpStandard -Plans 'ATP_ENTERPRISE', 'SAFEDOCS' -Cached ([PSCustomObject]@{ EnableATPForSPOTeamsODB = $true; EnableSafeDocs = $false; AllowSafeDocsOpen = $false }) -Remediate

        $Result.ExpectedValue.PSObject.Properties.Name | Should -BeExactly @('EnableATPForSPOTeamsODB', 'EnableSafeDocs', 'AllowSafeDocsOpen')
        $Result.Diff.Property | Should -BeExactly 'EnableSafeDocs'
        $script:Sent.Count | Should -Be 1
        $script:Sent[0].Keys | Sort-Object | Should -BeExactly @('AllowSafeDocsOpen', 'EnableATPForSPOTeamsODB', 'EnableSafeDocs')
        $script:Sent[0].EnableSafeDocs | Should -BeTrue
        $script:Sent[0].AllowSafeDocsOpen | Should -BeFalse
    }
}
