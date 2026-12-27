# Pester tests for the round trip between saving and deploying an auto-labeling policy: the template captured from a policy is in sync with that policy

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    Add-Type -Path (Join-Path $RepoRoot 'Shared/CIPPSharp/bin/CIPPSharp.dll') -ErrorAction SilentlyContinue
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Compare-CIPPAutoSensitivityLabelPolicy.ps1')
    $script:ReadsText = Get-Content (Join-Path $RepoRoot 'Tests/Security/Fixtures/AutoSensitivityLabelReads.json') -Raw
    $script:Expected = Get-Content (Join-Path $RepoRoot 'Tests/Security/Fixtures/AutoSensitivityLabelExpectedTemplates.json') -Raw | ConvertFrom-Json

    # The tenant as the capture saw it: every label, every policy and every rule, as Microsoft's list reads return them
    function Get-TenantReadSet {
        $Reads = $script:ReadsText | ConvertFrom-Json
        [pscustomobject]@{
            Labels   = @($Reads.Labels)
            Policies = @($Reads.Policies.PSObject.Properties.Value)
            Rules    = @($Reads.Rules.PSObject.Properties.Value | ForEach-Object { $_ })
        }
    }
    function Copy-Object($Value) { $Value | ConvertTo-Json -Depth 50 | ConvertFrom-Json }
}

Describe 'Compare-CIPPAutoSensitivityLabelPolicy round trip with the saved templates' {
    It 'finds the template captured from <Name> in sync with the policy it was captured from, with nothing to write' -ForEach @(
        @{ Name = 'Portal' }
        @{ Name = 'Flat' }
        @{ Name = 'Emails' }
    ) {
        $Reads = Get-TenantReadSet
        $Template = Copy-Object $script:Expected.$Name
        $Result = Compare-CIPPAutoSensitivityLabelPolicy -Template $Template -Labels $Reads.Labels -Policies $Reads.Policies -Rules $Reads.Rules
        $Result.State | Should -Be 'InSync'
        $Result.Name | Should -Be $Template.Name
        $Result.Writes | Should -BeNullOrEmpty
        $Result.Differences | Should -BeNullOrEmpty
        $Result.Extras | Should -BeNullOrEmpty
    }

    It 'leaves an enabled policy untouched when <Field> limits the template audience' -ForEach @(
        @{ Field = 'OneDriveSharedBy'; Value = @('someone@contoso.com') }
        @{ Field = 'OneDriveSharedByMemberOf'; Value = @('Finance team') }
        @{ Field = 'ExceptIfOneDriveSharedBy'; Value = @('someone@contoso.com') }
        @{ Field = 'ExceptIfOneDriveSharedByMemberOf'; Value = @('Finance team') }
        @{ Field = 'PolicyConstraints'; Value = '{"AdministrativeUnit":["11111111-aaaa-4aaa-8aaa-0000000000f1"]}' }
        @{ Field = 'PolicyConstraints'; Value = 'not json' }
    ) {
        $Reads = Get-TenantReadSet
        $Template = Copy-Object $script:Expected.Portal
        $Policy = $Reads.Policies.Where({ $_.Name -eq $Template.Name }, 'First')[0]
        $Policy.Mode = 'Enable'
        $Policy | Add-Member -NotePropertyName $Field -NotePropertyValue $Value -Force
        $Template.ApplySensitivityLabel.DisplayName = 'Public'
        $Result = Compare-CIPPAutoSensitivityLabelPolicy -Template $Template -Labels $Reads.Labels -Policies $Reads.Policies -Rules $Reads.Rules
        $Result.State | Should -Be 'ScopeDiffers'
        $Result.Writes | Should -BeNullOrEmpty
    }

    It 'does not count an administrative unit as the missing <Location> location on an update-only deploy' -ForEach @(
        @{ Location = 'OneDrive' }
        @{ Location = 'Exchange' }
    ) {
        $Reads = Get-TenantReadSet
        $Template = Copy-Object $script:Expected.Portal
        $Template.PSObject.Properties.Remove('SharePointLocation')
        $Template.PSObject.Properties.Remove('OneDriveLocation')
        $Policy = $Reads.Policies.Where({ $_.Name -eq $Template.Name }, 'First')[0]
        $Policy.Mode = 'Enable'
        $Policy.PolicyConstraints = '{"AdministrativeUnit":["11111111-aaaa-4aaa-8aaa-0000000000f1"]}'
        if ($Location -eq 'OneDrive') {
            $Policy.OneDriveLocation = @()
            $Reads.Rules = $Reads.Rules.Where({ $_.LogicalWorkload -ne 'OneDriveForBusiness' })
        } else {
            $Template.OverwriteLabel = $true
            $Template.ApplySensitivityLabelOverwriteWorkloads = 'Exchange'
        }
        $Reads.Rules = $Reads.Rules.Where({ $_.Name -ne 'Contoso Regulated Rule 1 identifiers-SPO' })
        $Result = Compare-CIPPAutoSensitivityLabelPolicy -Template $Template -Labels $Reads.Labels -Policies $Reads.Policies -Rules $Reads.Rules
        $Result.State | Should -Be 'ScopeDiffers'
        $Result.Writes | Should -BeNullOrEmpty
        $Result.Extras | Should -Not -Contain "$Location location"
    }

    It 'finds the tenant''s rules for <Name> one for one with the template''s, so the match above is not about an empty policy' -ForEach @(
        @{ Name = 'Portal'; Count = 8 }
        @{ Name = 'Flat'; Count = 4 }
        @{ Name = 'Emails'; Count = 1 }
    ) {
        $Reads = Get-TenantReadSet
        $Own = @($Reads.Rules.Where({ $_.ParentPolicyName -eq $script:Expected.$Name.Name }))
        $Own.Count | Should -Be $Count
        @($script:Expected.$Name.Rules).Count | Should -Be $Count
    }

    It 'finds a changed rule in the tenant different from the template captured before the change: <Name>' -ForEach @(
        @{ Name = 'Portal'; Rule = 'Contoso Regulated Rule 4 SSN low-SPO'; From = 'Low'; To = 'High' }
        @{ Name = 'Flat'; Rule = 'Contoso Flat SPO 1'; From = 'medium'; To = 'high' }
    ) {
        $Reads = Get-TenantReadSet
        $Row = $Reads.Rules.Where({ $_.Name -eq $Rule }, 'First')[0]
        $Pattern = '(?i)"confidencelevel"\s*:\s*"' + $From + '"'
        $Row.AdvancedRule | Should -Match $Pattern
        $Row.AdvancedRule = $Row.AdvancedRule -replace $Pattern, ('"Confidencelevel": "' + $To + '"')
        $Result = Compare-CIPPAutoSensitivityLabelPolicy -Template (Copy-Object $script:Expected.$Name) -Labels $Reads.Labels -Policies $Reads.Policies -Rules $Reads.Rules
        $Result.State | Should -Be 'Drift'
        @($Result.Writes.Cmdlet) | Should -Be @('Set-AutoSensitivityLabelRule', 'Set-AutoSensitivityLabelPolicy')
        @($Result.Differences) | Should -Be @("Condition/$Rule")
    }
}
