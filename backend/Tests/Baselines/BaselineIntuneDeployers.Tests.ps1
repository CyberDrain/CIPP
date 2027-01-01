# Backlog batch 5: the Intune policy deployers. Tests pin the parsing and gating decisions
# that fail silently - the settings catalog choice-suffix conventions, ASR presence-as-enabled,
# only-configured remediation grading, the Windows partner-data force rule, self-deploying
# mode's derivations, repair-in-place vs recreate, and the Chrome app's fingerprint gate.

BeforeAll {
    $script:RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $Baselines = Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public'
    . (Join-Path $script:RepoRoot 'Modules/CIPPCore/Public/Tools/ConvertTo-CIPPScriptBlockValue.ps1')

    function New-CIPPDbRequest { param($TenantFilter, $Type, $Fields) }
    function Write-LogMessage { param($API, $tenant, $message, $Sev, $LogData) }
    function Get-CIPPDbItem { param($TenantFilter, $Type, [switch]$CountsOnly) }
    function New-GraphGetRequest { param($uri, $tenantid, $AsApp) }
    function New-GraphPostRequest { param($uri, $tenantid, $type, $body, $AsApp, $ContentType) }
    function New-GraphBulkRequest { param($tenantid, $Requests) }
    function Set-CIPPDefenderAVPolicy { param($TenantFilter, $PolicySettings, $APIName, [switch]$TemplateOnly) }
    function Set-CIPPDefenderASRPolicy { param($TenantFilter, $ASR, $APIName, [switch]$TemplateOnly) }
    function Set-CIPPDefenderEDRPolicy { param($TenantFilter, $EDR, $APIName, [switch]$TemplateOnly) }
    function Set-CIPPDefenderExclusionPolicy { param($TenantFilter, $DefenderExclusions, $APIName, [switch]$TemplateOnly) }
    function Enable-CIPPMDEConnector { param($TenantFilter) }
    function Set-CIPPDefaultAPDeploymentProfile { param($TenantFilter, $DisplayName, $Description, $UserType, $DeploymentMode, $AssignTo, $GroupIds, $ExcludeGroupIds, [switch]$Reconcile, $DeviceNameTemplate, $AllowWhiteGlove, $CollectHash, $HideChangeAccount, $HidePrivacy, $HideTerms, $AutoKeyboard, $Language) }
    function Get-CIPPIntuneAssignmentTarget { param($AssignTo, $PolicyType) }
    function Compare-CIPPIntuneAssignments { param($ExistingAssignments, $ExpectedAssignTo, $PolicyType, $TenantFilter) }
    function Set-CIPPAssignedPolicy { param($PolicyId, $Type, $GroupName, $AssignmentMode, $TenantFilter, $APIName) }
    function Add-CIPPW32ScriptApplication { param($TenantFilter, $Properties) }
    function Set-CIPPAssignedApplication { param($ApplicationId, $TenantFilter, $GroupName, $ExcludeGroup, $Intent, $AppType, $APIName) }
    function New-CIPPApplicationCopy { param($App, $Tenant) }
    function Add-CIPPDelegatedPermission { param($RequiredResourceAccess, $ApplicationId, $TemplateId, $TenantFilter) }
    function Add-CIPPApplicationPermission { param($RequiredResourceAccess, $ApplicationId, $TemplateId, $TenantFilter) }
    function Add-CIPPServicePrincipalDirectoryRole { param($TenantFilter, $ServicePrincipalId, $RoleDefinitionIds, $Headers, $APIName) }
    function Get-CippTable { param($tablename) @{} }
    function Get-CIPPAzDataTableEntity { param($Filter) }
    function Add-CIPPAzDataTableEntity { param($Entity, [switch]$Force) }
    function Remove-AzDataTableEntity { param($Entity, [switch]$Force) }
    function Get-CIPPTenantLookup { @{} }
    function Get-CIPPTextReplacement { param($TenantFilter, $Text) $Text }
    function Get-NormalizedError { param($Message) "$Message" }
    function Get-CIPPBaselineDefinition {
        param($Name)
        Get-Content -Raw (Join-Path $script:RepoRoot "Config/BaselineStandards/Defender Standards/$Name.json") | ConvertFrom-Json
    }

    . (Join-Path $script:RepoRoot 'Modules/CIPPCore/Public/Get-CIPPIntuneCompareExclusions.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPCore/Public/Compare-CIPPIntuneObject.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPCore/Public/Get-CIPPTenantPartitionKey.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPCore/Public/Get-CIPPEnrollmentTimeDeviceMembershipTarget.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPCore/Public/Set-CIPPEnrollmentTimeDeviceMembershipTarget.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPCore/Public/Remove-CIPPEnrollmentTimeDeviceMembershipMarker.ps1')
    . (Join-Path $Baselines 'Helpers/Get-CIPPBaselineCommand.ps1')
    . (Join-Path $Baselines 'Helpers/Get-CIPPBaselineCacheRows.ps1')
    . (Join-Path $Baselines 'Helpers/Test-CIPPBaselineCacheCollected.ps1')
    . (Join-Path $Baselines 'Helpers/Get-CIPPBaselineDevicePrepGroup.ps1')
    . (Join-Path $Baselines 'Helpers/Test-CIPPBaselineDefenderAssignment.ps1')
    . (Join-Path $Baselines 'Helpers/Edit-CIPPBaselineDefenderPolicy.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPCore/Public/Get-CIPPIntuneAssignTarget.ps1')
    foreach ($Name in @('DefenderAVPolicy', 'DefenderASRPolicy', 'DefenderEDRPolicy', 'DefenderExclusionPolicy',
            'DefenderCompliancePolicy', 'AutopilotProfile', 'DevicePrepProfile', 'DeployCheckChromeExtension', 'AppDeploy')) {
        . (Join-Path $Baselines "PrepareHooks/Get-CIPPBaseline${Name}State.ps1")
        . (Join-Path $Baselines "Executors/Invoke-CIPPBaseline${Name}.ps1")
    }

    $script:Tenant = 'contoso.onmicrosoft.com'
    function ConvertTo-Cached { param([Parameter(ValueFromPipeline = $true)]$InputObject) process { $InputObject | ConvertTo-Json -Depth 25 | ConvertFrom-Json } }
    function Get-Verdict {
        param($Expected, $Current)
        $Projected = [PSCustomObject]@{}
        foreach ($Key in $Expected.PSObject.Properties.Name) { $Projected | Add-Member -NotePropertyName $Key -NotePropertyValue $Current.$Key }
        @(Compare-CIPPIntuneObject -ReferenceObject $Expected -DifferenceObject $Projected | Where-Object { $_ })
    }
    function New-ChoiceSetting { param($DefId, $Value) @{ settingInstance = @{ settingDefinitionId = $DefId; choiceSettingValue = @{ value = $Value } } } }
    Mock Get-CIPPDbItem { [PSCustomObject]@{ RowKey = 'X-Count'; DataCount = 1 } }
}

Describe 'Get-CIPPBaselineDefenderAVPolicyState' {
    BeforeAll {
        $DP = 'device_vendor_msft_policy_config_defender'
        $script:AvPolicy = @{ id = 'av-1'; name = 'Default AV Policy'; settings = @(
                (New-ChoiceSetting "${DP}_allowarchivescanning" "${DP}_allowarchivescanning_1")
                (New-ChoiceSetting "${DP}_allowrealtimemonitoring" "${DP}_allowrealtimemonitoring_1")
                (New-ChoiceSetting "${DP}_cloudblocklevel" "${DP}_cloudblocklevel_2")
                @{ settingInstance = @{ settingDefinitionId = "${DP}_avgcpuloadfactor"; simpleSettingValue = @{ value = 50 } } }
                @{ settingInstance = @{ settingDefinitionId = "${DP}_threatseveritydefaultaction"; groupSettingCollectionValue = @(@{ children = @(
                                @{ settingDefinitionId = "${DP}_threatseveritydefaultaction_lowseveritythreats"; choiceSettingValue = @{ value = 'x_quarantine' } }
                            ) }) } }
            ) }
    }

    It 'parses the choice-suffix conventions: _1 booleans, choice suffixes, integers, remediation children' {
        Mock New-CIPPDbRequest { @($script:AvPolicy | ConvertTo-Cached) }
        $Item = [PSCustomObject]@{ Variables = [PSCustomObject]@{ ScanArchives = $true; AllowRealTime = $true; CloudBlockLevel = [PSCustomObject]@{ value = '2' }; AvgCPULoadFactor = 50; RemediationLow = 'quarantine' } }
        $Prepared = Get-CIPPBaselineDefenderAVPolicyState -Item $Item -TenantFilter $script:Tenant
        $Prepared.Current.scanArchives | Should -BeTrue
        $Prepared.Current.cloudBlockLevel | Should -Be '2'
        $Prepared.Current.avgCPULoadFactor | Should -Be 50
        $Prepared.Current.remediationLow | Should -Be 'quarantine'
    }

    It 'grades a remediation action ONLY when the baseline configures it - the classic compared conditionally' {
        Mock New-CIPPDbRequest { @($script:AvPolicy | ConvertTo-Cached) }
        $Item = [PSCustomObject]@{ Variables = [PSCustomObject]@{ ScanArchives = $true } }
        $Prepared = Get-CIPPBaselineDefenderAVPolicyState -Item $Item -TenantFilter $script:Tenant
        $Prepared.Expected.PSObject.Properties.Name | Should -Not -Contain 'remediationLow'
        $Prepared.Expected.PSObject.Properties.Name | Should -Not -Contain 'remediationSevere'
    }

    It 'grades blank integers as the write-side defaults - the recreate writes 50/8, never 0' {
        Mock New-CIPPDbRequest { @($script:AvPolicy | ConvertTo-Cached) }
        $Item = [PSCustomObject]@{ Variables = [PSCustomObject]@{ ScanArchives = $true; AvgCPULoadFactor = ''; SignatureUpdateInterval = ''; CloudExtendedTimeout = '' } }
        $Prepared = Get-CIPPBaselineDefenderAVPolicyState -Item $Item -TenantFilter $script:Tenant
        $Prepared.Expected.avgCPULoadFactor | Should -Be 50
        $Prepared.Expected.signatureUpdateInterval | Should -Be 8
        $Prepared.Expected.cloudExtendedTimeout | Should -Be 0
    }

    It 'grades a choice setting ONLY when configured - the recreate omits blank ones' {
        Mock New-CIPPDbRequest { @($script:AvPolicy | ConvertTo-Cached) }
        $Item = [PSCustomObject]@{ Variables = [PSCustomObject]@{ ScanArchives = $true; EnableNetworkProtection = ''; SubmitSamplesConsent = $null } }
        $Prepared = Get-CIPPBaselineDefenderAVPolicyState -Item $Item -TenantFilter $script:Tenant
        $Prepared.Expected.PSObject.Properties.Name | Should -Not -Contain 'enableNetworkProtection'
        $Prepared.Expected.PSObject.Properties.Name | Should -Not -Contain 'cloudBlockLevel'
        $Prepared.Expected.PSObject.Properties.Name | Should -Not -Contain 'submitSamplesConsent'
    }

    It 'grades a configured choice setting against the policy, absent setting as empty' {
        Mock New-CIPPDbRequest { @($script:AvPolicy | ConvertTo-Cached) }
        $Item = [PSCustomObject]@{ Variables = [PSCustomObject]@{ EnableNetworkProtection = '0'; CloudBlockLevel = [PSCustomObject]@{ value = '2' } } }
        $Prepared = Get-CIPPBaselineDefenderAVPolicyState -Item $Item -TenantFilter $script:Tenant
        $Prepared.Expected.enableNetworkProtection | Should -Be '0'
        $Prepared.Current.enableNetworkProtection | Should -Be ''
        $Prepared.Expected.cloudBlockLevel | Should -Be '2'
        $Prepared.Current.cloudBlockLevel | Should -Be '2'
    }

    It 'grades PUA protection only when configured, against the policy suffix' {
        $Pua = @{ id = 'av-1'; name = 'Default AV Policy'; settings = @(New-ChoiceSetting "${DP}_puaprotection" "${DP}_puaprotection_2") }
        Mock New-CIPPDbRequest { @($Pua | ConvertTo-Cached) }
        $Blank = Get-CIPPBaselineDefenderAVPolicyState -Item ([PSCustomObject]@{ Variables = [PSCustomObject]@{ PUAProtection = '' } }) -TenantFilter $script:Tenant
        $Blank.Expected.PSObject.Properties.Name | Should -Not -Contain 'puaProtection'
        $Set = Get-CIPPBaselineDefenderAVPolicyState -Item ([PSCustomObject]@{ Variables = [PSCustomObject]@{ PUAProtection = [PSCustomObject]@{ value = '1' } } }) -TenantFilter $script:Tenant
        $Set.Expected.puaProtection | Should -Be '1'
        $Set.Current.puaProtection | Should -Be '2'
    }

    It 'passes PUA protection to the helper only when configured' {
        Mock New-GraphPostRequest { }
        Mock Set-CIPPDefenderAVPolicy { 'ok' }
        Invoke-CIPPBaselineDefenderAVPolicy -Remediate ([PSCustomObject]@{ puaProtection = '1' }) -TenantFilter $script:Tenant -Current ([PSCustomObject]@{ policyId = '' })
        Should -Invoke Set-CIPPDefenderAVPolicy -Times 1 -Exactly -ParameterFilter { $PolicySettings.PUAProtection.value -eq '1' }
        Invoke-CIPPBaselineDefenderAVPolicy -Remediate ([PSCustomObject]@{ scanArchives = $true }) -TenantFilter $script:Tenant -Current ([PSCustomObject]@{ policyId = '' })
        Should -Invoke Set-CIPPDefenderAVPolicy -Times 1 -Exactly -ParameterFilter { -not $PolicySettings.ContainsKey('PUAProtection') }
    }

    It 'the helper writes the PUA choice with the antivirus template references' {
        . (Join-Path $script:RepoRoot 'Modules/CIPPCore/Public/Set-CIPPDefenderAVPolicy.ps1')
        $Body = Set-CIPPDefenderAVPolicy -PolicySettings @{ PUAProtection = @{ value = '1' } } -TemplateOnly
        $Instance = @($Body.settings)[0].settingInstance
        $Instance.settingDefinitionId | Should -Be "${DP}_puaprotection"
        $Instance.choiceSettingValue.value | Should -Be "${DP}_puaprotection_1"
        $Instance.settingInstanceTemplateReference.settingInstanceTemplateId | Should -Be 'c0135c2a-f802-44f4-9b71-b0b976411b8c'
        $Instance.choiceSettingValue.settingValueTemplateReference.settingValueTemplateId | Should -Be '2d790211-18cb-4e32-b8cc-97407e2c0b45'
    }
}

Describe 'Defender antivirus recommended settings' {
    BeforeAll {
        . (Join-Path $script:RepoRoot 'Modules/CIPPCore/Public/Set-CIPPDefenderAVPolicy.ps1')
        . (Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public/Helpers/Expand-CIPPBaselineToken.ps1')
        . (Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public/Helpers/Invoke-CIPPBaselineStandard.ps1')
        function ConvertTo-CIPPODataFilterValue { param($Value) $Value }
        function Add-CIPPBaselineHistoryEvent { }
        function Set-CIPPBaselineResult { }
        function Send-CIPPBaselineAlert { }
        $P = 'device_vendor_msft_policy_config_defender'
        $C = 'device_vendor_msft_defender_configuration'
        $script:Picked = @(
            @{ Variable = 'PUAProtection'; Pick = '1'; Id = "${P}_puaprotection"; Instance = 'c0135c2a-f802-44f4-9b71-b0b976411b8c'; Template = '2d790211-18cb-4e32-b8cc-97407e2c0b45'; Sent = "${P}_puaprotection_1"; Property = 'puaProtection'; Graded = '1' }
            @{ Variable = 'ScheduledScanType'; Pick = '1'; Id = "${P}_scanparameter"; Instance = '27ca2652-46f3-4cc7-83f2-bf85ff722d84'; Template = '70c8f42e-ee6a-4ef1-a070-cb0e9d472581'; Sent = "${P}_scanparameter_1"; Property = 'scheduledScanType'; Graded = '1' }
            @{ Variable = 'ScheduledScanDay'; Pick = '0'; Id = "${P}_schedulescanday"; Instance = '087d3362-7e78-4983-96bc-1f4ea183f0e4'; Template = '7f4d9dda-6d48-4353-90ca-9fa7164c7215'; Sent = "${P}_schedulescanday_0"; Property = 'scheduledScanDay'; Graded = '0' }
            @{ Variable = 'ScheduledScanTime'; Pick = '0'; Id = "${P}_schedulescantime"; Instance = '66d36baa-74ee-498d-958a-af477008c850'; Template = 'a204c511-6130-473a-b05f-93bda521aba9'; Sent = 0; Property = 'scheduledScanTime'; Graded = '12:00 AM' }
            @{ Variable = 'DailyQuickScanTime'; Pick = '780'; Id = "${P}_schedulequickscantime"; Instance = '784a4af1-33fa-45f2-b945-138b7ff3bcb6'; Template = '5d5c55c8-1a4e-4272-830d-8dc64cd3ac03'; Sent = 780; Property = 'dailyQuickScanTime'; Graded = '1:00 PM' }
            @{ Variable = 'FileHashComputation'; Pick = '1'; Id = "${C}_enablefilehashcomputation"; Instance = '390f785e-e1d1-4df9-94c6-fb35a90686a0'; Template = '73a3f6bc-955a-43ec-888a-9fa1ab889b50'; Sent = "${C}_enablefilehashcomputation_1"; Property = 'fileHashComputation'; Graded = '1' }
            @{ Variable = 'HideExclusionsFromLocalAdmins'; Pick = '0'; Id = "${C}_hideexclusionsfromlocaladmins"; Instance = '08a46f8d-af16-425b-9344-4e990e7a443f'; Template = '95426658-c837-4aa1-bbc6-5426fd58c7ee'; Sent = "${C}_hideexclusionsfromlocaladmins_0"; Property = 'hideExclusionsFromLocalAdmins'; Graded = '0' }
        )
        function Invoke-AvRun {
            param($Variables, $Policy, [switch]$Remediate)
            $script:Policy = $Policy
            $Item = @{ TenantFilter = $script:Tenant; Standard = 'DefenderAVPolicy'; BaseName = 'DefenderAVPolicy'; Variables = $Variables; Tiers = @(); RemediateEnabled = [bool]$Remediate }
            Invoke-CIPPBaselineStandard -Item $Item -Mode 'run'
        }
    }

    BeforeEach {
        $script:Sent = $null
        Mock New-CIPPDbRequest { @($script:Policy) }
        Mock New-GraphPostRequest { $script:Sent = $body | ConvertFrom-Json -Depth 20; @{ id = 'new-id' } }
        $script:Other = [PSCustomObject]@{ id = 'x'; name = 'Another policy' }
    }

    It 'writes every picked setting with its template ids, midnight included, and grades it back' {
        $Variables = @{}
        foreach ($Row in $script:Picked) { $Variables[$Row.Variable] = @{ label = 'picked'; value = $Row.Pick } }
        $null = Invoke-AvRun -Variables $Variables -Policy $script:Other -Remediate
        foreach ($Row in $script:Picked) {
            $Instance = $script:Sent.settings.settingInstance.Where({ $_.settingDefinitionId -eq $Row.Id })[0]
            $Instance.settingInstanceTemplateReference.settingInstanceTemplateId | Should -Be $Row.Instance
            $Value = $Instance.choiceSettingValue ?? $Instance.simpleSettingValue
            $Value.settingValueTemplateReference.settingValueTemplateId | Should -Be $Row.Template
            $Value.value | Should -Be $Row.Sent
        }

        $Result = Invoke-AvRun -Variables $Variables -Policy $script:Sent
        $Result.Status | Should -Be 'Compliant'
        foreach ($Row in $script:Picked) { $Result.CurrentValue.($Row.Property) | Should -BeExactly $Row.Graded }

        $script:Sent.settings.Where({ $_.settingInstance.settingDefinitionId -like '*_puaprotection' })[0].settingInstance.choiceSettingValue.value = 'x_2'
        (Invoke-AvRun -Variables $Variables -Policy $script:Sent).Status | Should -Be 'Drift'
    }

    It 'treats midnight held as <Kind> as a value, to grade and to write' -ForEach @(
        @{ Kind = 'text'; Midnight = '0' }
        @{ Kind = 'a number'; Midnight = 0 }
    ) {
        $Policy = @{ id = 'p-1'; name = 'Default AV Policy'; settings = @() } | ConvertTo-Cached
        $Result = Invoke-AvRun -Variables @{ ScheduledScanTime = $Midnight } -Policy $Policy
        $Result.ExpectedValue.scheduledScanTime | Should -Be '12:00 AM'
        $Result.CurrentValue.scheduledScanTime | Should -Be ''
        $null = Invoke-AvRun -Variables @{ ScheduledScanTime = $Midnight } -Policy $script:Other -Remediate
        $script:Sent.settings.settingInstance.Where({ $_.settingDefinitionId -like '*_schedulescantime' }).simpleSettingValue.value | Should -Be 0
    }

    It 'neither sends nor grades a setting left <Blank>' -ForEach @(
        @{ Blank = 'out of the saved baseline'; Variables = @{} }
        @{ Blank = 'as empty text'; Variables = @{ PUAProtection = ''; ScheduledScanType = ''; ScheduledScanDay = ''; ScheduledScanTime = ''; DailyQuickScanTime = ''; FileHashComputation = ''; HideExclusionsFromLocalAdmins = '' } }
        @{ Blank = 'as null'; Variables = @{ PUAProtection = $null; ScheduledScanType = $null; ScheduledScanDay = $null; ScheduledScanTime = $null; DailyQuickScanTime = $null; FileHashComputation = $null; HideExclusionsFromLocalAdmins = $null } }
    ) {
        $Result = Invoke-AvRun -Variables $Variables.Clone() -Policy $script:Other -Remediate
        $script:Sent.settings.Count | Should -BeGreaterThan 0
        foreach ($Row in $script:Picked) {
            $script:Sent.settings.settingInstance.settingDefinitionId | Should -Not -Contain $Row.Id
            $Result.ExpectedValue.PSObject.Properties.Name | Should -Not -Contain $Row.Property
        }
    }

    It 'grades each time in the <_> drop-down as its own label' -ForEach @('ScheduledScanTime', 'DailyQuickScanTime') {
        $Options = (Get-CIPPBaselineDefinition -Name 'DefenderAVPolicy').variables.$_.options
        $Options.value | Should -Be @(0..23 | ForEach-Object { "$($_ * 60)" })
        $script:Policy = $script:Other
        foreach ($Option in $Options) {
            $Prepared = Get-CIPPBaselineDefenderAVPolicyState -Item ([PSCustomObject]@{ Variables = [PSCustomObject]@{ $_ = $Option.value } }) -TenantFilter $script:Tenant
            $Prepared.Expected.$_ | Should -BeExactly $Option.label
        }
    }
}

Describe 'Get-CIPPBaselineDefenderASRPolicyState' {
    BeforeAll {
        $ASR = 'device_vendor_msft_policy_config_defender_attacksurfacereductionrules'
        $script:AsrPolicy = @{ id = 'asr-1'; name = 'ASR Default rules'; settings = @(
                @{ settingInstance = @{ settingDefinitionId = $ASR; groupSettingCollectionValue = @(@{ children = @(
                                @{ settingDefinitionId = "${ASR}_blockadobereaderfromcreatingchildprocesses"; choiceSettingValue = @{ value = 'x_block' } }
                                @{ settingDefinitionId = "${ASR}_blockrebootingmachineinsafemode"; choiceSettingValue = @{ value = 'x_block' } }
                            ) }) } }
            ) }
        # Two rules, the second one in the mode under test.
        function Get-AsrState {
            param($SecondMode, [bool]$SecondWanted = $true, $FirstMode = 'block')
            $Policy = $script:AsrPolicy | ConvertTo-Cached
            $Children = $Policy.settings[0].settingInstance.groupSettingCollectionValue[0].children
            $Children[0].choiceSettingValue.value = "x_$FirstMode"
            $Children[1].choiceSettingValue.value = "x_$SecondMode"
            Mock New-CIPPDbRequest { @($Policy) }
            $Item = [PSCustomObject]@{ Variables = [PSCustomObject]@{ Mode = 'block'; BlockAdobeChild = $true; BlockSafeMode = $SecondWanted } }
            Get-CIPPBaselineDefenderASRPolicyState -Item $Item -TenantFilter $script:Tenant
        }
    }

    It 'a rule PRESENT in the group is enabled, and agreeing rules read as one mode' {
        Mock New-CIPPDbRequest { @($script:AsrPolicy | ConvertTo-Cached) }
        $Item = [PSCustomObject]@{ Variables = [PSCustomObject]@{ Mode = 'block'; BlockAdobeChild = $true; BlockSafeMode = $true } }
        $Prepared = Get-CIPPBaselineDefenderASRPolicyState -Item $Item -TenantFilter $script:Tenant
        $Prepared.Current.mode | Should -Be 'block'
        $Prepared.Current.blockAdobeChild | Should -BeTrue
        (Get-Verdict -Expected $Prepared.Expected -Current $Prepared.Current).Count | Should -Be 0
    }

    It 'a rule the baseline turns OFF but the policy carries is drift' {
        Mock New-CIPPDbRequest { @($script:AsrPolicy | ConvertTo-Cached) }
        $Item = [PSCustomObject]@{ Variables = [PSCustomObject]@{ Mode = 'block'; BlockAdobeChild = $true; BlockSafeMode = $false } }
        $Prepared = Get-CIPPBaselineDefenderASRPolicyState -Item $Item -TenantFilter $script:Tenant
        (Get-Verdict -Expected $Prepared.Expected -Current $Prepared.Current).Count | Should -BeGreaterThan 0
    }

    It 'names a later rule that is in another mode' {
        $Prepared = Get-AsrState -SecondMode 'audit'
        $Prepared.Current.mode | Should -BeExactly 'Not in block mode: Block rebooting machine in safe mode (audit)'
        $Prepared.Current.blockSafeMode | Should -BeTrue
    }

    It 'a rule set to off is not enabled, and is named when the baseline wants it on' {
        $Prepared = Get-AsrState -SecondMode 'off'
        $Prepared.Current.blockSafeMode | Should -BeFalse
        $Prepared.Current.mode | Should -BeExactly 'Not in block mode: Block rebooting machine in safe mode (off)'
    }

    It 'a rule set to off that the baseline turns off is not drift' {
        $Prepared = Get-AsrState -SecondMode 'off' -SecondWanted $false
        $Prepared.Current.mode | Should -BeExactly 'block'
        (Get-Verdict -Expected $Prepared.Expected -Current $Prepared.Current).Count | Should -Be 0
    }

    It 'rules that agree on another mode read as that mode alone' {
        (Get-AsrState -FirstMode 'audit' -SecondMode 'audit').Current.mode | Should -BeExactly 'audit'
    }
}

Describe 'Defender attack surface rule exclusions' {
    BeforeAll {
        . (Join-Path $script:RepoRoot 'Modules/CIPPCore/Public/Set-CIPPDefenderASRPolicy.ps1')
        $script:Asr = 'device_vendor_msft_policy_config_defender_attacksurfacereductionrules'
        function New-Rule {
            param($Name, $Mode, [string]$Excluded)
            $Id = "$($script:Asr)_$Name"
            $Children = if ($Excluded) { @(@{ '@odata.type' = '#microsoft.graph.deviceManagementConfigurationSimpleSettingCollectionInstance'; settingDefinitionId = "${Id}_perruleexclusions"; simpleSettingCollectionValue = @(@{ value = $Excluded }) }) } else { @() }
            @{ settingDefinitionId = $Id; choiceSettingValue = @{ value = "${Id}_$Mode"; children = @($Children) } }
        }
    }

    It 'writes back the exclusions of the rules that stay on, and only those' {
        Mock New-GraphPostRequest { }
        $Rules = @(
            New-Rule 'blockadobereaderfromcreatingchildprocesses' 'audit' 'C:\Adobe.exe'
            New-Rule 'blockrebootingmachineinsafemode' 'block' 'C:\Safe.exe'
            New-Rule 'blockwin32apicallsfromofficemacros' 'block'
        )
        $Policy = @{ id = 'asr-1'; name = 'ASR Default rules'; settings = @(@{ settingInstance = @{ settingDefinitionId = $script:Asr; groupSettingCollectionValue = @(@{ children = $Rules }) } }) } | ConvertTo-Cached
        Mock New-CIPPDbRequest { @($Policy) }
        $Item = [PSCustomObject]@{ Variables = [PSCustomObject]@{ Mode = 'audit'; BlockAdobeChild = $true; BlockWin32Macro = $true } }
        $Prepared = Get-CIPPBaselineDefenderASRPolicyState -Item $Item -TenantFilter $script:Tenant

        Invoke-CIPPBaselineDefenderASRPolicy -Remediate ([PSCustomObject]@{ mode = 'audit'; blockAdobeChild = $true; blockWin32Macro = $true }) -TenantFilter $script:Tenant -Current $Prepared.Current

        Should -Invoke New-GraphPostRequest -Times 1 -Exactly -ParameterFilter {
            $Sent = @(($body | ConvertFrom-Json).settings[0].settingInstance.groupSettingCollectionValue[0].children)
            $type -eq 'PUT' -and $Sent.Count -eq 2 -and $body -notlike '*Safe.exe*' -and
            $Sent.Where({ $_.settingDefinitionId -like '*adobereader*' }).choiceSettingValue.children[0].simpleSettingCollectionValue[0].value -eq 'C:\Adobe.exe' -and
            -not $Sent.Where({ $_.settingDefinitionId -like '*win32api*' }).choiceSettingValue.children
        }
    }

    It 'sends the rules as a list when only one is on, on <Path>' -ForEach @(
        @{ Path = 'create'; Current = $null; Method = 'POST' }
        @{ Path = 'repair'; Current = [PSCustomObject]@{ policyId = 'asr-1' }; Method = 'PUT' }
    ) {
        Mock New-GraphGetRequest { }
        Mock New-GraphPostRequest { @{ id = 'asr-1' } }
        Invoke-CIPPBaselineDefenderASRPolicy -Remediate ([PSCustomObject]@{ blockAdobeChild = $true }) -TenantFilter $script:Tenant -Current $Current

        Should -Invoke New-GraphPostRequest -Times 1 -Exactly -ParameterFilter { $type -eq $Method -and $body -match '"children":\[\{' }
    }

    It 'writes back the policy-wide exclusion list' {
        Mock New-GraphPostRequest { }
        $Only = 'device_vendor_msft_policy_config_defender_attacksurfacereductiononlyexclusions'
        $Policy = @{ id = 'asr-1'; name = 'ASR Default rules'; settings = @(
                @{ id = '0'; settingInstance = @{ settingDefinitionId = $script:Asr; groupSettingCollectionValue = @(@{ children = @(New-Rule 'blockadobereaderfromcreatingchildprocesses' 'audit') }) } }
                @{ id = '1'; settingInstance = @{ '@odata.type' = '#microsoft.graph.deviceManagementConfigurationSimpleSettingCollectionInstance'; settingDefinitionId = $Only; simpleSettingCollectionValue = @(@{ value = 'C:\Line\app.exe' }) } }
            ) } | ConvertTo-Cached
        Mock New-CIPPDbRequest { @($Policy) }
        $Prepared = Get-CIPPBaselineDefenderASRPolicyState -Item ([PSCustomObject]@{ Variables = [PSCustomObject]@{ BlockAdobeChild = $true } }) -TenantFilter $script:Tenant

        Invoke-CIPPBaselineDefenderASRPolicy -Remediate ([PSCustomObject]@{ blockAdobeChild = $true }) -TenantFilter $script:Tenant -Current $Prepared.Current

        Should -Invoke New-GraphPostRequest -Times 1 -Exactly -ParameterFilter {
            $Sent = @(($body | ConvertFrom-Json).settings)
            $type -eq 'PUT' -and $Sent.Count -eq 2 -and
            $Sent[1].settingInstance.settingDefinitionId -eq $Only -and
            $Sent[1].settingInstance.simpleSettingCollectionValue[0].value -eq 'C:\Line\app.exe'
        }
    }
}

Describe 'Defender Intune policy assignment' {
    BeforeAll {
        function New-GraphGetRequest { param($uri, $tenantid) }
        . (Join-Path $script:RepoRoot 'Modules/CIPPCore/Public/Get-CIPPIntuneAssignmentTarget.ps1')
        . (Join-Path $script:RepoRoot 'Modules/CIPPCore/Public/Compare-CIPPIntuneAssignments.ps1')
        $script:Devices = @{ target = @{ '@odata.type' = '#microsoft.graph.allDevicesAssignmentTarget' } }
        $script:Users = @{ target = @{ '@odata.type' = '#microsoft.graph.allLicensedUsersAssignmentTarget' } }
        $script:Group = @{ target = @{ '@odata.type' = '#microsoft.graph.groupAssignmentTarget'; groupId = 'g-1' } }
        function Get-State {
            param($Standard, $Assignments, $AssignTo)
            $Names = @{ DefenderAVPolicy = 'Default AV Policy'; DefenderASRPolicy = 'ASR Default rules'; DefenderEDRPolicy = 'EDR Configuration'; DefenderExclusionPolicy = 'Default AV Exclusion Policy' }
            $Policy = @{ id = 'p-1'; name = $Names[$Standard]; settings = @(); assignments = @($Assignments) } | ConvertTo-Cached
            Mock New-CIPPDbRequest { @($Policy) }
            $Item = [PSCustomObject]@{ Variables = [PSCustomObject]@{ excludedPaths = 'C:\Temp'; AssignTo = $AssignTo } }
            & "Get-CIPPBaseline${Standard}State" -Item $Item -TenantFilter $script:Tenant
        }
    }

    It '<_> grades the assignment only when the baseline names a target' -ForEach @('DefenderAVPolicy', 'DefenderASRPolicy', 'DefenderEDRPolicy', 'DefenderExclusionPolicy') {
        $Named = Get-State -Standard $_ -Assignments @() -AssignTo 'AllDevices'
        $Named.Expected.isAssigned | Should -BeTrue
        $Named.Current.isAssigned | Should -BeFalse
        (Get-State -Standard $_ -Assignments @($script:Devices) -AssignTo 'AllDevices').Current.isAssigned | Should -BeTrue
        foreach ($Unnamed in 'none', $null) {
            $Prepared = Get-State -Standard $_ -Assignments @($script:Group) -AssignTo $Unnamed
            $Prepared.Expected.PSObject.Properties.Name | Should -Not -Contain 'isAssigned'
            $Prepared.Current.PSObject.Properties.Name | Should -Not -Contain 'isAssigned'
        }
    }

    It '<Name> repairs assignment drift without replacing settings unless they also differ' -ForEach @(
        @{ Name = 'DefenderAVPolicy'; Params = @{ PolicySettings = @{ AllowRealTime = $true; AvgCPULoadFactor = 50; SignatureUpdateInterval = 8; EnableNetworkProtection = @{ value = '1' } } }; Variables = @{ AllowRealTime = $true } }
        @{ Name = 'DefenderASRPolicy'; Params = @{ ASR = @{ BlockAdobeChild = $true; BlockWin32Macro = $true } }; Variables = @{ BlockAdobeChild = $true; BlockWin32Macro = $true } }
        @{ Name = 'DefenderEDRPolicy'; Params = @{ EDR = @{ SampleSharing = $true } }; Variables = @{ SampleSharing = $true } }
        @{ Name = 'DefenderExclusionPolicy'; Params = @{ DefenderExclusions = @{ excludedPaths = @('C:\Temp') } }; Variables = @{ excludedPaths = 'C:\Temp' } }
    ) {
        . (Join-Path $script:RepoRoot "Modules/CIPPCore/Public/Set-CIPP${Name}.ps1")
        $Policy = & "Set-CIPP$Name" @Params -TemplateOnly
        $Policy.id = 'p-1'
        $Policy.assignments = @()
        Mock New-CIPPDbRequest { @($Policy | ConvertTo-Cached) }
        Mock New-GraphPostRequest { }
        Mock Set-CIPPAssignedPolicy { }
        $Variables.AssignTo = 'AllDevices'
        $Item = [PSCustomObject]@{ Variables = [PSCustomObject]$Variables }

        $Prepared = & "Get-CIPPBaseline${Name}State" -Item $Item -TenantFilter $script:Tenant
        (Get-Verdict -Expected $Prepared.Expected -Current $Prepared.Current).Property | Should -Be 'isAssigned'
        & "Invoke-CIPPBaseline$Name" -Remediate $Item.Variables -TenantFilter $script:Tenant -Current $Prepared.Current
        Should -Invoke New-GraphPostRequest -Times 0 -Exactly
        Should -Invoke Set-CIPPAssignedPolicy -Times 1 -Exactly -ParameterFilter { $PolicyId -eq 'p-1' -and $GroupName -eq 'AllDevices' -and $AssignmentMode -eq 'replace' }

        $Policy.settings = @()
        $Prepared = & "Get-CIPPBaseline${Name}State" -Item $Item -TenantFilter $script:Tenant
        & "Invoke-CIPPBaseline$Name" -Remediate $Item.Variables -TenantFilter $script:Tenant -Current $Prepared.Current
        Should -Invoke New-GraphPostRequest -Times 1 -Exactly -ParameterFilter { $type -eq 'PUT' }
        Should -Invoke Set-CIPPAssignedPolicy -Times 2 -Exactly
    }

    It 'wants exactly the named target, and never reads the tenant to decide' {
        Mock New-GraphGetRequest { }
        (Get-State -Standard 'DefenderAVPolicy' -Assignments @($script:Group) -AssignTo 'AllDevices').Current.isAssigned | Should -BeFalse
        (Get-State -Standard 'DefenderAVPolicy' -Assignments @($script:Devices, $script:Group) -AssignTo 'AllDevices').Current.isAssigned | Should -BeFalse
        (Get-State -Standard 'DefenderAVPolicy' -Assignments @($script:Devices, $script:Users) -AssignTo 'AllDevices').Current.isAssigned | Should -BeFalse
        $Filtered = @{ target = @{ '@odata.type' = '#microsoft.graph.allDevicesAssignmentTarget'; deviceAndAppManagementAssignmentFilterId = 'f-1'; deviceAndAppManagementAssignmentFilterType = 'include' } }
        (Get-State -Standard 'DefenderAVPolicy' -Assignments @($Filtered) -AssignTo 'AllDevices').Current.isAssigned | Should -BeFalse
        (Get-State -Standard 'DefenderAVPolicy' -Assignments @($script:Devices, $script:Users) -AssignTo 'AllDevicesAndUsers').Current.isAssigned | Should -BeTrue
        Should -Invoke New-GraphGetRequest -Times 0 -Exactly
    }

    It 'does not read an unknown compare as drift' {
        Mock Compare-CIPPIntuneAssignments { [PSCustomObject]@{ Matched = $null; Unknown = $true } }
        (Get-State -Standard 'DefenderAVPolicy' -Assignments @() -AssignTo 'AllDevices').Current.isAssigned | Should -BeTrue
    }
}

Describe 'Defender Intune policy repair' {
    BeforeEach {
        Mock New-GraphPostRequest { }
        Mock Set-CIPPAssignedPolicy { }
    }

    It '<Name> updates the policy in place and assigns only when the target does not match' -ForEach @(
        @{ Name = 'DefenderAVPolicy'; Remediate = @{ scanArchives = $true; assignTo = 'AllDevices' } }
        @{ Name = 'DefenderASRPolicy'; Remediate = @{ blockAdobeChild = $true; assignTo = 'AllDevices' } }
        @{ Name = 'DefenderEDRPolicy'; Remediate = @{ sampleSharing = $true; assignTo = 'AllDevices' } }
        @{ Name = 'DefenderExclusionPolicy'; Remediate = @{ excludedPaths = 'C:\Temp'; assignTo = 'AllDevices' } }
    ) {
        Mock "Set-CIPP${Name}" { @{ name = 'Built by the helper' } }
        $Spec = [PSCustomObject]$Remediate
        & "Invoke-CIPPBaseline$Name" -Remediate $Spec -TenantFilter $script:Tenant -Current ([PSCustomObject]@{ policyId = 'p-1'; isAssigned = $true })
        Should -Invoke New-GraphPostRequest -Times 1 -Exactly -ParameterFilter { $type -eq 'PUT' -and $uri -like "*configurationPolicies('p-1')" -and $body -eq '{"name":"Built by the helper"}' }
        Should -Invoke "Set-CIPP${Name}" -Times 1 -Exactly -ParameterFilter { $TemplateOnly }
        Should -Invoke Set-CIPPAssignedPolicy -Times 0 -Exactly

        & "Invoke-CIPPBaseline$Name" -Remediate $Spec -TenantFilter $script:Tenant -Current ([PSCustomObject]@{ policyId = 'p-1'; isAssigned = $false })
        Should -Invoke New-GraphPostRequest -Times 2 -Exactly -ParameterFilter { $type -eq 'PUT' }
        Should -Invoke New-GraphPostRequest -Times 0 -Exactly -ParameterFilter { $type -ne 'PUT' }
        Should -Invoke Set-CIPPAssignedPolicy -Times 1 -Exactly -ParameterFilter { $PolicyId -eq 'p-1' -and $Type -eq 'configurationPolicies' -and $GroupName -eq 'AllDevices' -and $AssignmentMode -eq 'replace' }
    }

    It '<Name> leaves the policy alone when the baseline switches everything off' -ForEach @(
        @{ Name = 'DefenderASRPolicy'; Message = 'No attack surface rule is switched on*' }
        @{ Name = 'DefenderEDRPolicy'; Message = 'Both EDR settings are switched off*' }
    ) {
        Mock "Set-CIPP${Name}" { }
        { & "Invoke-CIPPBaseline$Name" -Remediate ([PSCustomObject]@{}) -TenantFilter $script:Tenant -Current ([PSCustomObject]@{ policyId = 'p-1' }) } | Should -Throw $Message
        Should -Invoke New-GraphPostRequest -Times 0 -Exactly
    }
}

Describe 'Get-CIPPBaselineDefenderEDRPolicyState' {
    It 'config is correct only when the configuration type is auto-from-connector' {
        Mock New-CIPPDbRequest { @(@{ id = 'edr-1'; name = 'EDR Configuration'; settings = @(
                    (New-ChoiceSetting 'device_vendor_msft_windowsadvancedthreatprotection_configurationtype' 'x_onboardingblob')
                    (New-ChoiceSetting 'device_vendor_msft_windowsadvancedthreatprotection_configuration_samplesharing' 'x_1')
                ) } | ConvertTo-Cached) }
        $Item = [PSCustomObject]@{ Variables = [PSCustomObject]@{ Config = $true; SampleSharing = $true } }
        $Prepared = Get-CIPPBaselineDefenderEDRPolicyState -Item $Item -TenantFilter $script:Tenant
        $Prepared.Current.config | Should -BeFalse
        $Prepared.Current.sampleSharing | Should -BeTrue
        (Get-Verdict -Expected $Prepared.Expected -Current $Prepared.Current).Count | Should -BeGreaterThan 0
    }
}

Describe 'Get-CIPPBaselineDefenderExclusionPolicyState' {
    It 'grades the three collections as sorted sets - order never matters, extras are drift' {
        Mock New-CIPPDbRequest { @(@{ id = 'excl-1'; name = 'Default AV Exclusion Policy'; settings = @(
                    @{ settingInstance = @{ settingDefinitionId = 'device_vendor_msft_policy_config_defender_excludedpaths'; simpleSettingCollectionValue = @(@{ value = 'C:\Temp' }, @{ value = 'C:\App' }) } }
                ) } | ConvertTo-Cached) }
        $Item = [PSCustomObject]@{ Variables = [PSCustomObject]@{ excludedPaths = 'C:\App, C:\Temp' } }
        $Prepared = Get-CIPPBaselineDefenderExclusionPolicyState -Item $Item -TenantFilter $script:Tenant
        (Get-Verdict -Expected $Prepared.Expected -Current $Prepared.Current).Count | Should -Be 0
        $Item2 = [PSCustomObject]@{ Variables = [PSCustomObject]@{ excludedPaths = 'C:\App' } }
        $Prepared2 = Get-CIPPBaselineDefenderExclusionPolicyState -Item $Item2 -TenantFilter $script:Tenant
        (Get-Verdict -Expected $Prepared2.Expected -Current $Prepared2.Current).Count | Should -BeGreaterThan 0
    }

    It 'ALL-EMPTY collections report No Data - a zero-exclusion policy never materializes' {
        Mock New-CIPPDbRequest { @() }
        $Item = [PSCustomObject]@{ Variables = [PSCustomObject]@{ excludedExtensions = ''; excludedPaths = ''; excludedProcesses = '' } }
        (Get-CIPPBaselineDefenderExclusionPolicyState -Item $Item -TenantFilter $script:Tenant).Current | Should -BeNullOrEmpty
    }

    It 'sends ONLY the configured collections to the helper' {
        Mock New-GraphPostRequest { }
        Mock Set-CIPPDefenderExclusionPolicy { 'ok' }
        Invoke-CIPPBaselineDefenderExclusionPolicy -Remediate ([PSCustomObject]@{ excludedPaths = 'C:\Temp' }) -TenantFilter $script:Tenant -Current ([PSCustomObject]@{ policyId = '' })
        Should -Invoke Set-CIPPDefenderExclusionPolicy -Times 1 -Exactly -ParameterFilter {
            $DefenderExclusions.ContainsKey('excludedPaths') -and -not $DefenderExclusions.ContainsKey('excludedExtensions') -and -not $DefenderExclusions.ContainsKey('excludedProcesses')
        }
    }
}

Describe 'Get-CIPPBaselineDefenderCompliancePolicyState' {
    It 'connecting Windows FORCES the Windows partner-data block on - Microsoft enforces it' {
        Mock New-CIPPDbRequest { [PSCustomObject]@{ id = 'c'; partnerState = 'enabled'; windowsEnabled = $true; windowsDeviceBlockedOnMissingPartnerData = $true; microsoftDefenderForEndpointAttachEnabled = $true } }
        $Item = [PSCustomObject]@{ Variables = [PSCustomObject]@{ ConnectWindows = $true; windowsDeviceBlockedOnMissingPartnerData = $false } }
        $Prepared = Get-CIPPBaselineDefenderCompliancePolicyState -Item $Item -TenantFilter $script:Tenant
        $Prepared.Expected.windowsDeviceBlockedOnMissingPartnerData | Should -BeTrue
    }

    It 'connecting macOS FORCES the macOS partner-data block on - Microsoft enforces it (issue 785)' {
        Mock New-CIPPDbRequest { [PSCustomObject]@{ id = 'c'; partnerState = 'enabled'; macEnabled = $true; macDeviceBlockedOnMissingPartnerData = $true } }
        $Item = [PSCustomObject]@{ Variables = [PSCustomObject]@{ ConnectMac = $true; macDeviceBlockedOnMissingPartnerData = $false } }
        $Prepared = Get-CIPPBaselineDefenderCompliancePolicyState -Item $Item -TenantFilter $script:Tenant
        $Prepared.Expected.macDeviceBlockedOnMissingPartnerData | Should -BeTrue
        (Get-Verdict -Expected $Prepared.Expected -Current $Prepared.Current).Count | Should -Be 0
    }

    It 'leaves the macOS partner-data block alone when macOS is not connected' {
        Mock New-CIPPDbRequest { [PSCustomObject]@{ id = 'c'; partnerState = 'enabled'; macEnabled = $false; macDeviceBlockedOnMissingPartnerData = $false; microsoftDefenderForEndpointAttachEnabled = $true } }
        $Item = [PSCustomObject]@{ Variables = [PSCustomObject]@{ ConnectMac = $false; macDeviceBlockedOnMissingPartnerData = $false } }
        $Prepared = Get-CIPPBaselineDefenderCompliancePolicyState -Item $Item -TenantFilter $script:Tenant
        $Prepared.Expected.macDeviceBlockedOnMissingPartnerData | Should -BeFalse
    }

    It 'a missing connector grades every surface false, not an error' {
        Mock New-CIPPDbRequest { [PSCustomObject]@{ partnerState = 'notSetUp' } }
        $Item = [PSCustomObject]@{ Variables = [PSCustomObject]@{ ConnectWindows = $true } }
        $Prepared = Get-CIPPBaselineDefenderCompliancePolicyState -Item $Item -TenantFilter $script:Tenant
        $Prepared.Current.windowsEnabled | Should -BeFalse
        $Prepared.Current.connectorExists | Should -BeFalse
        (Get-Verdict -Expected $Prepared.Expected -Current $Prepared.Current).Count | Should -BeGreaterThan 0
    }

    It 'a missing connector is non-compliant even when every switch is off, so it still gets created' {
        Mock New-CIPPDbRequest { [PSCustomObject]@{ partnerState = 'notSetUp' } }
        $Prepared = Get-CIPPBaselineDefenderCompliancePolicyState -Item ([PSCustomObject]@{ Variables = [PSCustomObject]@{} }) -TenantFilter $script:Tenant
        (Get-Verdict -Expected $Prepared.Expected -Current $Prepared.Current).Count | Should -BeGreaterThan 0
    }

    It 'grades the connection from the cache and never asks Graph' {
        Mock New-CIPPDbRequest { [PSCustomObject]@{ id = 'c'; partnerState = 'enabled'; windowsEnabled = $true; windowsDeviceBlockedOnMissingPartnerData = $true } }
        Mock New-GraphGetRequest { }
        $Prepared = Get-CIPPBaselineDefenderCompliancePolicyState -Item ([PSCustomObject]@{ Variables = [PSCustomObject]@{ ConnectWindows = $true } }) -TenantFilter $script:Tenant
        (Get-Verdict -Expected $Prepared.Expected -Current $Prepared.Current).Count | Should -Be 0
        Should -Invoke New-GraphGetRequest -Times 0 -Exactly
    }

    It 'a connection that reports <State> is drift that names the state' -ForEach @(
        @{ State = 'unresponsive' }
        @{ State = 'error' }
        @{ State = 'unavailable' }
        @{ State = 'notSetUp' }
    ) {
        Mock New-CIPPDbRequest { [PSCustomObject]@{ id = 'c'; partnerState = $State } }
        $Prepared = Get-CIPPBaselineDefenderCompliancePolicyState -Item ([PSCustomObject]@{ Variables = [PSCustomObject]@{} }) -TenantFilter $script:Tenant
        @(Get-Verdict -Expected $Prepared.Expected -Current $Prepared.Current).Property | Should -Be 'partnerState'
        $Prepared.Current.partnerState | Should -Be $State
    }

    It 'a set up connector with no platform switched on reads available and is compliant' {
        Mock New-CIPPDbRequest { [PSCustomObject]@{ id = 'c'; partnerState = 'available' } }
        $Prepared = Get-CIPPBaselineDefenderCompliancePolicyState -Item ([PSCustomObject]@{ Variables = [PSCustomObject]@{} }) -TenantFilter $script:Tenant
        (Get-Verdict -Expected $Prepared.Expected -Current $Prepared.Current).Count | Should -Be 0
    }

    It 'gives no current value when the cache holds <Name>' -ForEach @(
        @{ Name = 'no row'; Row = $null }
        @{ Name = 'a failed read'; Row = [PSCustomObject]@{ partnerState = 'unavailable' } }
    ) {
        Mock New-CIPPDbRequest { $Row }
        $Prepared = Get-CIPPBaselineDefenderCompliancePolicyState -Item ([PSCustomObject]@{ Variables = [PSCustomObject]@{} }) -TenantFilter $script:Tenant
        $Prepared.Current | Should -BeNullOrEmpty
    }

    It 'the MDE attach flag follows the AllowMEMEnforceCompliance switch instead of always grading true (issue 1219)' {
        Mock New-CIPPDbRequest { [PSCustomObject]@{ id = 'c'; partnerState = 'available'; microsoftDefenderForEndpointAttachEnabled = $true } }
        $Off = Get-CIPPBaselineDefenderCompliancePolicyState -Item ([PSCustomObject]@{ Variables = [PSCustomObject]@{ AllowMEMEnforceCompliance = $false } }) -TenantFilter $script:Tenant
        $Off.Expected.microsoftDefenderForEndpointAttachEnabled | Should -BeFalse
        (Get-Verdict -Expected $Off.Expected -Current $Off.Current).Count | Should -BeGreaterThan 0

        $On = Get-CIPPBaselineDefenderCompliancePolicyState -Item ([PSCustomObject]@{ Variables = [PSCustomObject]@{ AllowMEMEnforceCompliance = $true } }) -TenantFilter $script:Tenant
        $On.Expected.microsoftDefenderForEndpointAttachEnabled | Should -BeTrue
        (Get-Verdict -Expected $On.Expected -Current $On.Current).Count | Should -Be 0
    }

    It 'the executor writes the MDE attach flag from the switch (issue 1219)' -ForEach @(
        @{ Switch = $false }
        @{ Switch = $true }
    ) {
        Mock Enable-CIPPMDEConnector { [PSCustomObject]@{ Success = $true } }
        Mock New-GraphPostRequest { }
        Invoke-CIPPBaselineDefenderCompliancePolicy -Remediate ([PSCustomObject]@{ allowMEMEnforceCompliance = $Switch }) -TenantFilter $script:Tenant -Current ([PSCustomObject]@{ connectorExists = $true })
        Should -Invoke New-GraphPostRequest -Times 1 -Exactly -ParameterFilter {
            $type -eq 'PATCH' -and ($body | ConvertFrom-Json).microsoftDefenderForEndpointAttachEnabled -eq $Switch
        }
    }

    It 'the executor updates the connector that provisioning has just created' {
        Mock Enable-CIPPMDEConnector { [PSCustomObject]@{ Success = $true } }
        Mock New-GraphPostRequest { }
        Invoke-CIPPBaselineDefenderCompliancePolicy -Remediate ([PSCustomObject]@{ connectWindows = $true }) -TenantFilter $script:Tenant -Current ([PSCustomObject]@{ connectorExists = $false })
        Should -Invoke New-GraphPostRequest -Times 1 -Exactly -ParameterFilter { $type -eq 'PATCH' -and $uri -like '*/fc780465-2017-40d4-a0c5-307022471b92' }
        Should -Invoke New-GraphPostRequest -Times 0 -Exactly -ParameterFilter { $type -eq 'POST' }
    }

    It 'the executor leaves a <State> connection that already matches alone and says what to check' -ForEach @(
        @{ State = 'unresponsive' }
        @{ State = 'error' }
    ) {
        Mock Enable-CIPPMDEConnector { [PSCustomObject]@{ Success = $true } }
        Mock New-GraphPostRequest { }
        { Invoke-CIPPBaselineDefenderCompliancePolicy -Remediate ([PSCustomObject]@{}) -TenantFilter $script:Tenant -Current ([PSCustomObject]@{ partnerState = $State; settingsDiffer = $false }) } | Should -Throw "*'$State'*Defender portal*"
        Should -Invoke Enable-CIPPMDEConnector -Times 0 -Exactly
        Should -Invoke New-GraphPostRequest -Times 0 -Exactly
    }

    It 'the executor writes settings that differ to an unresponsive connector without provisioning it again' {
        Mock Enable-CIPPMDEConnector { [PSCustomObject]@{ Success = $true } }
        Mock New-GraphPostRequest { }
        { Invoke-CIPPBaselineDefenderCompliancePolicy -Remediate ([PSCustomObject]@{ connectWindows = $true }) -TenantFilter $script:Tenant -Current ([PSCustomObject]@{ partnerState = 'unresponsive'; settingsDiffer = $true }) } | Should -Throw
        Should -Invoke Enable-CIPPMDEConnector -Times 0 -Exactly
        Should -Invoke New-GraphPostRequest -Times 1 -Exactly -ParameterFilter { $type -eq 'PATCH' }
    }

    It 'refuses to write when the MDE connector cannot be enabled' {
        Mock Enable-CIPPMDEConnector { [PSCustomObject]@{ Success = $false; ErrorMessage = 'no license' } }
        Mock New-GraphPostRequest { }
        { Invoke-CIPPBaselineDefenderCompliancePolicy -Remediate ([PSCustomObject]@{ connectWindows = $true }) -TenantFilter $script:Tenant -Current ([PSCustomObject]@{ connectorExists = $false }) } | Should -Throw
        Should -Invoke New-GraphPostRequest -Times 0 -Exactly
    }
}

Describe 'Get-CIPPBaselineAutopilotProfileState' {
    BeforeAll {
        $script:ApProfile = @{ id = 'ap-1'; displayName = 'CIPP Autopilot'; description = 'd'; deviceNameTemplate = ''; locale = ''
            preprovisioningAllowed = $false; hardwareHashExtractionEnabled = $true
            outOfBoxExperienceSetting = @{ deviceUsageType = 'shared'; privacySettingsHidden = $true; eulaHidden = $true; keyboardSelectionPageSkipped = $true; userType = 'standard' } }
    }

    It 'self-deploying mode forces White Glove off and drops userType from the grade' {
        Mock New-CIPPDbRequest { @($script:ApProfile | ConvertTo-Cached) }
        $Item = [PSCustomObject]@{ Variables = [PSCustomObject]@{ DisplayName = 'CIPP Autopilot'; Description = 'd'; SelfDeployingMode = $true; AllowWhiteGlove = $true; CollectHash = $true; HidePrivacy = $true; HideTerms = $true; AutoKeyboard = $true; NotLocalAdmin = $true } }
        $Prepared = Get-CIPPBaselineAutopilotProfileState -Item $Item -TenantFilter $script:Tenant
        $Prepared.Expected.preprovisioningAllowed | Should -BeFalse
        $Prepared.Expected.PSObject.Properties.Name | Should -Not -Contain 'userType'
        (Get-Verdict -Expected $Prepared.Expected -Current $Prepared.Current).Count | Should -Be 0
    }

    It 'an empty baseline language matches a profile with no locale' {
        Mock New-CIPPDbRequest { @($script:ApProfile | ConvertTo-Cached) }
        $Item = [PSCustomObject]@{ Variables = [PSCustomObject]@{ DisplayName = 'CIPP Autopilot'; Description = 'd'; SelfDeployingMode = $true; CollectHash = $true; HidePrivacy = $true; HideTerms = $true; AutoKeyboard = $true } }
        $Prepared = Get-CIPPBaselineAutopilotProfileState -Item $Item -TenantFilter $script:Tenant
        $Prepared.Current.locale | Should -Be $Prepared.Expected.locale
    }

    It 'locale grades '''' and ''os-default'' as the SAME posture in every combination - Graph flips between them by write path' {
        # Create normalizes '' to 'os-default'; update stores the literal ''. Grading them
        # apart flip-flops forever, so OS-default intent tolerates both representations.
        foreach ($Pair in @(@('', 'os-default'), @('os-default', ''), @('', ''), @('os-default', 'os-default'))) {
            $ProfileCopy = $script:ApProfile.Clone(); $ProfileCopy.locale = $Pair[1]
            Mock New-CIPPDbRequest { @($script:LocaleProfile | ConvertTo-Cached) }
            $script:LocaleProfile = $ProfileCopy
            $Item = [PSCustomObject]@{ Variables = [PSCustomObject]@{ DisplayName = 'CIPP Autopilot'; Description = 'd'; Languages = $Pair[0]; SelfDeployingMode = $true; CollectHash = $true; HidePrivacy = $true; HideTerms = $true; AutoKeyboard = $true } }
            $Prepared = Get-CIPPBaselineAutopilotProfileState -Item $Item -TenantFilter $script:Tenant
            $Prepared.Current.locale | Should -Be $Prepared.Expected.locale -Because "configured '$($Pair[0])' vs stored '$($Pair[1])'"
        }
    }

    It 'an option-object DisplayName ({label, value}) unwraps instead of stringifying into the title' {
        # Legacy saves stored the identity as an option object; interpolating it raw
        # deployed profiles literally named '@{label=...}'.
        $script:LocaleProfile = $script:ApProfile.Clone()
        $script:LocaleProfile.displayName = 'CIPP Autopilot'
        Mock New-CIPPDbRequest { @($script:LocaleProfile | ConvertTo-Cached) }
        $Item = [PSCustomObject]@{ Variables = [PSCustomObject]@{ DisplayName = [PSCustomObject]@{ label = 'CIPP Autopilot'; value = 'CIPP Autopilot' }; Description = 'd'; SelfDeployingMode = $true; CollectHash = $true; HidePrivacy = $true; HideTerms = $true; AutoKeyboard = $true } }
        $Prepared = Get-CIPPBaselineAutopilotProfileState -Item $Item -TenantFilter $script:Tenant
        $Prepared.Expected.displayName | Should -Be 'CIPP Autopilot'
        $Prepared.Current.profileExists | Should -BeTrue
        Mock Set-CIPPDefaultAPDeploymentProfile { }
        Invoke-CIPPBaselineAutopilotProfile -Remediate ([PSCustomObject]@{ displayName = [PSCustomObject]@{ label = 'CIPP Autopilot'; value = 'CIPP Autopilot' } }) -TenantFilter $script:Tenant -Current $null
        Should -Invoke Set-CIPPDefaultAPDeploymentProfile -Times 1 -Exactly -ParameterFilter { $DisplayName -eq 'CIPP Autopilot' }
    }

    It 'a REAL locale still grades exactly - the equivalence never blesses en-US against os-default' {
        $ProfileCopy = $script:ApProfile.Clone(); $ProfileCopy.locale = 'en-US'
        $script:LocaleProfile = $ProfileCopy
        Mock New-CIPPDbRequest { @($script:LocaleProfile | ConvertTo-Cached) }
        $Item = [PSCustomObject]@{ Variables = [PSCustomObject]@{ DisplayName = 'CIPP Autopilot'; Description = 'd'; Languages = 'os-default'; SelfDeployingMode = $true; CollectHash = $true; HidePrivacy = $true; HideTerms = $true; AutoKeyboard = $true } }
        $Prepared = Get-CIPPBaselineAutopilotProfileState -Item $Item -TenantFilter $script:Tenant
        $Prepared.Current.locale | Should -Be 'en-US'
        $Prepared.Expected.locale | Should -Be 'os-default'
    }

    Context 'assignments' {
        BeforeAll {
            function New-ApItem {
                param([hashtable]$Extra = @{})
                $Variables = [ordered]@{ DisplayName = 'CIPP Autopilot'; Description = 'd'; SelfDeployingMode = $true; CollectHash = $true; HidePrivacy = $true; HideTerms = $true; AutoKeyboard = $true }
                foreach ($Key in $Extra.Keys) { $Variables[$Key] = $Extra[$Key] }
                [PSCustomObject]@{ Variables = [PSCustomObject]$Variables }
            }
            function New-ApAssignment { param($Type, $GroupId) @{ id = "a-$Type-$GroupId"; target = @{ '@odata.type' = "#microsoft.graph.$Type"; groupId = $GroupId } } }
            function Set-ApAssignment { param($Assignments) $script:AssignedProfile = $script:ApProfile.Clone(); $script:AssignedProfile.assignments = @($Assignments) }
        }
        BeforeEach {
            Mock New-CIPPDbRequest { @($script:AssignedProfile | ConvertTo-Cached) }
            Mock New-GraphGetRequest -ParameterFilter { $uri -like '*/groups*' } -MockWith {
                @(
                    [PSCustomObject]@{ id = 'g-dev'; displayName = 'AP Devices' }
                    [PSCustomObject]@{ id = 'g-ex'; displayName = 'AP Excluded' }
                )
            }
        }

        It 'legacy AssignToAllDevices=true against an all-devices assignment grades clean, and manual groups are left alone' {
            Set-ApAssignment @((New-ApAssignment 'allDevicesAssignmentTarget'), (New-ApAssignment 'exclusionGroupAssignmentTarget' 'g-manual'))
            $Prepared = Get-CIPPBaselineAutopilotProfileState -Item (New-ApItem @{ AssignToAllDevices = $true }) -TenantFilter $script:Tenant
            (Get-Verdict -Expected $Prepared.Expected -Current $Prepared.Current).Count | Should -Be 0
            $Prepared.StrictCompare | Should -Contain 'assignedToAllDevices'
        }

        It 'custom group mode against an all-devices assignment drifts on the assignment fields only' {
            Set-ApAssignment @(New-ApAssignment 'allDevicesAssignmentTarget')
            $Prepared = Get-CIPPBaselineAutopilotProfileState -Item (New-ApItem @{ AssignTo = [PSCustomObject]@{ label = 'Custom group(s)'; value = 'customGroup' }; customGroup = 'AP Dev*' }) -TenantFilter $script:Tenant
            $Drift = @(Get-Verdict -Expected $Prepared.Expected -Current $Prepared.Current)
            @($Drift.Property | Sort-Object) | Should -Be @('assignedToAllDevices', 'includeGroups')
            $Prepared.Expected.includeGroups | Should -Be 'AP Devices (g-dev)'
            @($Prepared.StrictCompare | Sort-Object) | Should -Be @('assignedToAllDevices', 'excludeGroups', 'includeGroups')
        }

        It 'a Graph failure while resolving groups mirrors the expected assignment instead of drifting' {
            Set-ApAssignment @(New-ApAssignment 'allDevicesAssignmentTarget')
            Mock New-GraphGetRequest -ParameterFilter { $uri -like '*/groups*' } -MockWith { throw 'graph down' }
            $Prepared = Get-CIPPBaselineAutopilotProfileState -Item (New-ApItem @{ AssignTo = 'customGroup'; customGroup = 'AP Devices' }) -TenantFilter $script:Tenant
            (Get-Verdict -Expected $Prepared.Expected -Current $Prepared.Current).Count | Should -Be 0
        }

        It 'compares exclude groups' {
            Set-ApAssignment @(New-ApAssignment 'allDevicesAssignmentTarget')
            $Item = New-ApItem @{ AssignTo = 'allDevices'; excludeGroup = 'AP Excl*' }
            $Prepared = Get-CIPPBaselineAutopilotProfileState -Item $Item -TenantFilter $script:Tenant
            @((Get-Verdict -Expected $Prepared.Expected -Current $Prepared.Current).Property) | Should -Be @('excludeGroups')
            $Prepared.Expected.excludeGroups | Should -Be 'AP Excluded (g-ex)'

            Set-ApAssignment @((New-ApAssignment 'allDevicesAssignmentTarget'), (New-ApAssignment 'exclusionGroupAssignmentTarget' 'g-ex'))
            $Prepared = Get-CIPPBaselineAutopilotProfileState -Item $Item -TenantFilter $script:Tenant
            (Get-Verdict -Expected $Prepared.Expected -Current $Prepared.Current).Count | Should -Be 0
        }

        It 'the executor resolves groups and reconciles through the helper' {
            Mock Set-CIPPDefaultAPDeploymentProfile { }
            Invoke-CIPPBaselineAutopilotProfile -Remediate ([PSCustomObject]@{ displayName = 'CIPP Autopilot'; assignTo = 'customGroup'; customGroup = 'AP Dev*'; excludeGroup = 'AP Excl*' }) -TenantFilter $script:Tenant -Current $null
            Should -Invoke Set-CIPPDefaultAPDeploymentProfile -Times 1 -Exactly -ParameterFilter {
                $AssignTo -eq $false -and $Reconcile -and (@($GroupIds) -join ',') -eq 'g-dev' -and (@($ExcludeGroupIds) -join ',') -eq 'g-ex'
            }
        }

        It 'the executor never reconciles a legacy baseline or an unmatched custom group' {
            Mock Set-CIPPDefaultAPDeploymentProfile { }
            Mock Write-LogMessage { }
            Invoke-CIPPBaselineAutopilotProfile -Remediate ([PSCustomObject]@{ displayName = 'CIPP Autopilot'; assignToAllDevices = $true }) -TenantFilter $script:Tenant -Current $null
            Should -Invoke Set-CIPPDefaultAPDeploymentProfile -Times 1 -Exactly -ParameterFilter { $AssignTo -eq $true -and -not $Reconcile }
            Invoke-CIPPBaselineAutopilotProfile -Remediate ([PSCustomObject]@{ displayName = 'CIPP Autopilot'; assignTo = 'customGroup'; customGroup = 'Nope' }) -TenantFilter $script:Tenant -Current $null
            Should -Invoke Set-CIPPDefaultAPDeploymentProfile -Times 1 -Exactly -ParameterFilter { $AssignTo -eq $false -and -not $Reconcile -and @($GroupIds).Count -eq 0 }
            Should -Invoke Write-LogMessage -ParameterFilter { $Sev -eq 'Warning' -and $message -like '*Nope*' }
        }
    }
}

Describe 'Get-CIPPBaselineDevicePrepProfileState' {
    BeforeAll {
        $script:DppPolicy = @{ id = 'dpp-1'; name = 'CIPP Device Prep'; templateReference = @{ templateId = '80d33118-b7b4-40d8-b15f-81be745e053f_1' }; assignments = @(@{ target = @{ '@odata.type' = '#microsoft.graph.groupAssignmentTarget'; groupId = 'g1' } }); settings = @(
                (New-ChoiceSetting 'enrollment_autopilot_dpp_deploymentmode' 'enrollment_autopilot_dpp_deploymentmode_0')
                (New-ChoiceSetting 'enrollment_autopilot_dpp_deploymenttype' 'enrollment_autopilot_dpp_deploymenttype_0')
                (New-ChoiceSetting 'enrollment_autopilot_dpp_jointype' 'enrollment_autopilot_dpp_jointype_0')
                (New-ChoiceSetting 'enrollment_autopilot_dpp_accountype' 'enrollment_autopilot_dpp_accountype_1')
                (New-ChoiceSetting 'enrollment_autopilot_dpp_allowskip' 'enrollment_autopilot_dpp_allowskip_0')
                (New-ChoiceSetting 'enrollment_autopilot_dpp_allowdiagnostics' 'enrollment_autopilot_dpp_allowdiagnostics_0')
                @{ settingInstance = @{ settingDefinitionId = 'enrollment_autopilot_dpp_timeout'; simpleSettingValue = @{ value = 60 } } }
                @{ settingInstance = @{ settingDefinitionId = 'enrollment_autopilot_dpp_customerrormessage'; simpleSettingValue = @{ value = 'msg' } } }
                @{ settingInstance = @{ settingDefinitionId = 'enrollment_autopilot_dpp_devicesecuritygroupids'; simpleSettingValue = @{ value = '' } } }
            ) }
    }

    It 'EMPTY-STRING timeout and error message grade as the defaults the executor writes' {
        # '' survives ?? (only null falls through) and [int]'' is 0 - which graded
        # timeout 0 / message '' against the 60 / default text the executor deploys.
        Mock New-CIPPDbRequest { @($script:DppPolicy | ConvertTo-Cached) }
        Mock Compare-CIPPIntuneAssignments { [PSCustomObject]@{ Unknown = $true } }
        $Item = [PSCustomObject]@{ Variables = [PSCustomObject]@{ ProfileName = 'CIPP Device Prep'; Timeout = ''; CustomErrorMessage = ''; AssignTo = 'none' } }
        $Prepared = Get-CIPPBaselineDevicePrepProfileState -Item $Item -TenantFilter $script:Tenant
        $Prepared.Expected.timeout | Should -Be 60
        $Prepared.Expected.customErrorMessage | Should -Match 'support person'
    }

    It 'an UNKNOWN assignment lookup leaves the dimension out of the grade entirely' {
        Mock New-CIPPDbRequest { @($script:DppPolicy | ConvertTo-Cached) }
        Mock Compare-CIPPIntuneAssignments { [PSCustomObject]@{ Unknown = $true; Matched = $false } }
        $Item = [PSCustomObject]@{ Variables = [PSCustomObject]@{ ProfileName = 'CIPP Device Prep'; CustomErrorMessage = 'msg'; AssignTo = 'AllDevicesAndUsers' } }
        $Prepared = Get-CIPPBaselineDevicePrepProfileState -Item $Item -TenantFilter $script:Tenant
        $Prepared.Expected.PSObject.Properties.Name | Should -Not -Contain 'isAssigned'
        $Prepared.Current.settingsCorrect | Should -BeTrue
    }

    It 'a readable mismatched assignment grades isAssigned false while settings stay correct' {
        Mock New-CIPPDbRequest { @($script:DppPolicy | ConvertTo-Cached) }
        Mock Compare-CIPPIntuneAssignments { [PSCustomObject]@{ Unknown = $false; Matched = $false } }
        $Item = [PSCustomObject]@{ Variables = [PSCustomObject]@{ ProfileName = 'CIPP Device Prep'; CustomErrorMessage = 'msg'; AssignTo = 'AllDevicesAndUsers' } }
        $Prepared = Get-CIPPBaselineDevicePrepProfileState -Item $Item -TenantFilter $script:Tenant
        $Prepared.Current.isAssigned | Should -BeFalse
        $Prepared.Current.settingsCorrect | Should -BeTrue
        (Get-Verdict -Expected $Prepared.Expected -Current $Prepared.Current).Count | Should -BeGreaterThan 0
    }

    It 'reads deviceGroupId from the membership target, not from the settings string' {
        # The devicesecuritygroupids string the portal displays is not what Intune enrols
        # devices into - the cache carries only the string, so this has to be a live read.
        Mock New-CIPPDbRequest { @($script:DppPolicy | ConvertTo-Cached) }
        Mock Compare-CIPPIntuneAssignments { [PSCustomObject]@{ Unknown = $true } }
        Mock New-GraphGetRequest { @([PSCustomObject]@{ id = 'device-group-1'; displayName = 'DPP Devices' }) }
        Mock Get-CIPPAzDataTableEntity { }
        Mock New-GraphPostRequest { [PSCustomObject]@{ enrollmentTimeDeviceMembershipTargets = @([PSCustomObject]@{ targetType = 'staticSecurityGroup'; targetId = 'device-group-1' }) } }
        # The cache string is deliberately EMPTY here: the live action must win over it.
        $Item = [PSCustomObject]@{ Variables = [PSCustomObject]@{ ProfileName = 'CIPP Device Prep'; CustomErrorMessage = 'msg'; DeviceGroupName = 'DPP Devices'; AssignTo = 'none' } }
        $Prepared = Get-CIPPBaselineDevicePrepProfileState -Item $Item -TenantFilter $script:Tenant
        Should -Invoke New-GraphPostRequest -Times 1 -Exactly -ParameterFilter { $uri -like "*configurationPolicies('dpp-1')/retrieveEnrollmentTimeDeviceMembershipTarget" }
        $Prepared.Current.deviceGroupId | Should -Be 'device-group-1'
        $Prepared.Expected.deviceGroupId | Should -Be 'device-group-1'
        # Repairable in place: applying the group must never send the profile down recreate.
        $Prepared.Current.settingsCorrect | Should -BeTrue
    }

    It 'the MARKER answers only when the action does not route' {
        Mock New-CIPPDbRequest { @($script:DppPolicy | ConvertTo-Cached) }
        Mock Compare-CIPPIntuneAssignments { [PSCustomObject]@{ Unknown = $true } }
        Mock New-GraphGetRequest { @([PSCustomObject]@{ id = 'device-group-1'; displayName = 'DPP Devices' }) }
        Mock New-GraphGetRequest -ParameterFilter { $uri -like '*/owners*' } { @([PSCustomObject]@{ id = 'sp-1'; appId = 'f1346770-5b25-470b-88bd-d5744ab7952c' }) }
        Mock Get-CIPPAzDataTableEntity { [PSCustomObject]@{ PartitionKey = $script:Tenant; RowKey = 'dpp-1'; GroupId = 'device-group-1' } }
        Mock New-GraphPostRequest { throw 'No OData route exists' }
        $Item = [PSCustomObject]@{ Variables = [PSCustomObject]@{ ProfileName = 'CIPP Device Prep'; CustomErrorMessage = 'msg'; DeviceGroupName = 'DPP Devices'; AssignTo = 'none' } }
        $Prepared = Get-CIPPBaselineDevicePrepProfileState -Item $Item -TenantFilter $script:Tenant
        # The action is attempted first and fails; the marker is what answers.
        Should -Invoke New-GraphPostRequest -Times 1 -Exactly -ParameterFilter { $uri -like '*retrieveEnrollmentTimeDeviceMembershipTarget' }
        $Prepared.Current.deviceGroupId | Should -Be 'device-group-1'
        (Get-Verdict -Expected $Prepared.Expected -Current $Prepared.Current).Count | Should -Be 0
    }

    It 'a MISSING membership target grades as a deviation while the settings stay correct' {
        Mock New-CIPPDbRequest { @($script:DppPolicy | ConvertTo-Cached) }
        Mock Compare-CIPPIntuneAssignments { [PSCustomObject]@{ Unknown = $true } }
        Mock Get-CIPPAzDataTableEntity { }
        Mock New-GraphGetRequest { @([PSCustomObject]@{ id = 'device-group-1'; displayName = 'DPP Devices' }) }
        Mock New-GraphPostRequest { [PSCustomObject]@{ enrollmentTimeDeviceMembershipTargets = @() } }
        $Item = [PSCustomObject]@{ Variables = [PSCustomObject]@{ ProfileName = 'CIPP Device Prep'; CustomErrorMessage = 'msg'; DeviceGroupName = 'DPP Devices'; AssignTo = 'none' } }
        $Prepared = Get-CIPPBaselineDevicePrepProfileState -Item $Item -TenantFilter $script:Tenant
        $Prepared.Current.deviceGroupId | Should -Be ''
        (Get-Verdict -Expected $Prepared.Expected -Current $Prepared.Current).Count | Should -BeGreaterThan 0
        $Prepared.Current.settingsCorrect | Should -BeTrue
    }

    It 'the settings string alone never vouches for the profile - no marker grades as deviated' {
        # Every create writes the string whether or not the group was ever applied, so a
        # half-deployed profile would otherwise grade as healthy forever.
        $PolicyCopy = $script:DppPolicy.Clone()
        $PolicyCopy.settings = @($script:DppPolicy.settings | Where-Object { $_.settingInstance.settingDefinitionId -ne 'enrollment_autopilot_dpp_devicesecuritygroupids' }) +
        @(@{ settingInstance = @{ settingDefinitionId = 'enrollment_autopilot_dpp_devicesecuritygroupids'; simpleSettingValue = @{ value = 'device-group-1' } } })
        $script:StringOnlyPolicy = $PolicyCopy
        Mock New-CIPPDbRequest { @($script:StringOnlyPolicy | ConvertTo-Cached) }
        Mock Compare-CIPPIntuneAssignments { [PSCustomObject]@{ Unknown = $true } }
        Mock New-GraphGetRequest { @([PSCustomObject]@{ id = 'device-group-1'; displayName = 'DPP Devices' }) }
        Mock Get-CIPPAzDataTableEntity { }
        Mock New-GraphPostRequest { throw 'No OData route exists' }
        $Item = [PSCustomObject]@{ Variables = [PSCustomObject]@{ ProfileName = 'CIPP Device Prep'; CustomErrorMessage = 'msg'; DeviceGroupName = 'DPP Devices'; AssignTo = 'none' } }
        $Prepared = Get-CIPPBaselineDevicePrepProfileState -Item $Item -TenantFilter $script:Tenant
        $Prepared.Current.deviceGroupId | Should -Be ''
        (Get-Verdict -Expected $Prepared.Expected -Current $Prepared.Current).Count | Should -BeGreaterThan 0
        $Prepared.Current.settingsCorrect | Should -BeTrue
    }

    It 'an EXPECTED group that does not exist leaves the dimension out - nothing here can create it' {
        Mock New-CIPPDbRequest { @($script:DppPolicy | ConvertTo-Cached) }
        Mock Compare-CIPPIntuneAssignments { [PSCustomObject]@{ Unknown = $true } }
        Mock New-GraphGetRequest { @() }
        Mock Get-CIPPAzDataTableEntity { }
        Mock New-GraphPostRequest { throw 'should not be called' }
        $Item = [PSCustomObject]@{ Variables = [PSCustomObject]@{ ProfileName = 'CIPP Device Prep'; CustomErrorMessage = 'msg'; DeviceGroupName = 'DPP Devices'; AssignTo = 'none' } }
        $Prepared = Get-CIPPBaselineDevicePrepProfileState -Item $Item -TenantFilter $script:Tenant
        $Prepared.Expected.PSObject.Properties.Name | Should -Not -Contain 'deviceGroupId'
        $Prepared.Current.PSObject.Properties.Name | Should -Not -Contain 'deviceGroupId'
        (Get-Verdict -Expected $Prepared.Expected -Current $Prepared.Current).Count | Should -Be 0
    }

    It 'an EXISTING group without the Provisioning Client as owner grades as drift, settings stay correct' {
        Mock New-CIPPDbRequest { @($script:DppPolicy | ConvertTo-Cached) }
        Mock Compare-CIPPIntuneAssignments { [PSCustomObject]@{ Unknown = $true } }
        Mock Get-CIPPAzDataTableEntity { [PSCustomObject]@{ PartitionKey = $script:Tenant; RowKey = 'dpp-1'; GroupId = 'device-group-1' } }
        Mock New-GraphPostRequest { throw 'No OData route exists' }
        Mock New-GraphGetRequest { @([PSCustomObject]@{ id = 'device-group-1'; displayName = 'DPP Devices' }) }
        Mock New-GraphGetRequest -ParameterFilter { $uri -like '*groups/device-group-1/owners*' } { @([PSCustomObject]@{ id = 'user-1'; appId = $null }) }
        $Item = [PSCustomObject]@{ Variables = [PSCustomObject]@{ ProfileName = 'CIPP Device Prep'; CustomErrorMessage = 'msg'; DeviceGroupName = 'DPP Devices'; AssignTo = 'none' } }
        $Prepared = Get-CIPPBaselineDevicePrepProfileState -Item $Item -TenantFilter $script:Tenant
        $Prepared.Expected.deviceGroupProvisioningOwner | Should -BeTrue
        $Prepared.Current.deviceGroupProvisioningOwner | Should -BeFalse
        (Get-Verdict -Expected $Prepared.Expected -Current $Prepared.Current).Count | Should -Be 1
        $Prepared.Current.settingsCorrect | Should -BeTrue
    }

    It 'an owner already present grades compliant' {
        Mock New-CIPPDbRequest { @($script:DppPolicy | ConvertTo-Cached) }
        Mock Compare-CIPPIntuneAssignments { [PSCustomObject]@{ Unknown = $true } }
        Mock Get-CIPPAzDataTableEntity { [PSCustomObject]@{ PartitionKey = $script:Tenant; RowKey = 'dpp-1'; GroupId = 'device-group-1' } }
        Mock New-GraphPostRequest { throw 'No OData route exists' }
        Mock New-GraphGetRequest { @([PSCustomObject]@{ id = 'device-group-1'; displayName = 'DPP Devices' }) }
        Mock New-GraphGetRequest -ParameterFilter { $uri -like '*groups/device-group-1/owners*' } { @([PSCustomObject]@{ id = 'user-1' }, [PSCustomObject]@{ id = 'sp-1'; appId = 'f1346770-5b25-470b-88bd-d5744ab7952c' }) }
        $Item = [PSCustomObject]@{ Variables = [PSCustomObject]@{ ProfileName = 'CIPP Device Prep'; CustomErrorMessage = 'msg'; DeviceGroupName = 'DPP Devices'; AssignTo = 'none' } }
        $Prepared = Get-CIPPBaselineDevicePrepProfileState -Item $Item -TenantFilter $script:Tenant
        $Prepared.Current.deviceGroupProvisioningOwner | Should -BeTrue
        (Get-Verdict -Expected $Prepared.Expected -Current $Prepared.Current).Count | Should -Be 0
    }

    It 'no device group configured leaves ownership ungraded' {
        Mock New-CIPPDbRequest { @($script:DppPolicy | ConvertTo-Cached) }
        Mock Compare-CIPPIntuneAssignments { [PSCustomObject]@{ Unknown = $true } }
        Mock New-GraphGetRequest { throw 'should not be called' }
        $Item = [PSCustomObject]@{ Variables = [PSCustomObject]@{ ProfileName = 'CIPP Device Prep'; CustomErrorMessage = 'msg'; AssignTo = 'none' } }
        $Prepared = Get-CIPPBaselineDevicePrepProfileState -Item $Item -TenantFilter $script:Tenant
        $Prepared.Expected.PSObject.Properties.Name | Should -Not -Contain 'deviceGroupProvisioningOwner'
        Should -Invoke New-GraphGetRequest -Times 0 -Exactly
    }

    It 'a same-named policy from another template is NOT the profile, so the executor never deletes it' {
        $Other = $script:DppPolicy.Clone()
        $Other.templateReference = @{ templateId = 'some-other-template_1' }
        $script:OtherPolicy = $Other
        Mock New-CIPPDbRequest { @($script:OtherPolicy | ConvertTo-Cached) }
        Mock Compare-CIPPIntuneAssignments { [PSCustomObject]@{ Unknown = $true } }
        $Item = [PSCustomObject]@{ Variables = [PSCustomObject]@{ ProfileName = 'CIPP Device Prep'; CustomErrorMessage = 'msg'; AssignTo = 'none' } }
        $Prepared = Get-CIPPBaselineDevicePrepProfileState -Item $Item -TenantFilter $script:Tenant
        $Prepared.Current.profileExists | Should -BeFalse
        $Prepared.Current.policyId | Should -Be ''

        Mock Get-CIPPIntuneAssignmentTarget { [PSCustomObject]@{ Targets = @(); Unsupported = $null } }
        Mock New-GraphPostRequest { [PSCustomObject]@{ id = 'dpp-new' } }
        Invoke-CIPPBaselineDevicePrepProfile -Remediate ([PSCustomObject]@{ profileName = 'CIPP Device Prep'; assignTo = 'none' }) -TenantFilter $script:Tenant -Current $Prepared.Current
        Should -Invoke New-GraphPostRequest -Times 0 -Exactly -ParameterFilter { $type -eq 'DELETE' }
    }

    It 'owner-only drift adds the Provisioning Client through owners/$ref IN PLACE - no delete, no recreate' {
        Mock Get-CIPPIntuneAssignmentTarget { [PSCustomObject]@{ Targets = @(); Unsupported = $null } }
        Mock New-GraphGetRequest { @([PSCustomObject]@{ id = 'device-group-1'; displayName = 'DPP Devices' }) }
        Mock New-GraphGetRequest -ParameterFilter { $uri -like '*servicePrincipals*' } { [PSCustomObject]@{ id = 'sp-1' } }
        Mock New-GraphPostRequest { }
        Mock Write-LogMessage { }
        $Remediate = [PSCustomObject]@{ profileName = 'CIPP Device Prep'; assignTo = 'none'; deviceGroupName = 'DPP Devices' }
        $Current = [PSCustomObject]@{ policyId = 'dpp-1'; settingsCorrect = $true; deviceGroupId = 'device-group-1'; deviceGroupProvisioningOwner = $false }
        Invoke-CIPPBaselineDevicePrepProfile -Remediate $Remediate -TenantFilter $script:Tenant -Current $Current
        Should -Invoke New-GraphPostRequest -Times 1 -Exactly
        Should -Invoke New-GraphPostRequest -Times 1 -Exactly -ParameterFilter {
            $uri -eq 'https://graph.microsoft.com/v1.0/groups/device-group-1/owners/$ref' -and $type -eq 'POST' -and
            ($body | ConvertFrom-Json).'@odata.id' -eq 'https://graph.microsoft.com/v1.0/directoryObjects/sp-1'
        }
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $message -like '*Provisioning Client as owner*' -and $Sev -eq 'Info' }
    }

    It 'an "already exists" owner response is treated as success' {
        Mock Get-CIPPIntuneAssignmentTarget { [PSCustomObject]@{ Targets = @(); Unsupported = $null } }
        Mock New-GraphGetRequest { @([PSCustomObject]@{ id = 'device-group-1'; displayName = 'DPP Devices' }) }
        Mock New-GraphGetRequest -ParameterFilter { $uri -like '*servicePrincipals*' } { [PSCustomObject]@{ id = 'sp-1' } }
        Mock New-GraphPostRequest { throw 'One or more added object references already exist for the following modified properties: owners.' }
        Mock Write-LogMessage { }
        $Remediate = [PSCustomObject]@{ profileName = 'CIPP Device Prep'; assignTo = 'none'; deviceGroupName = 'DPP Devices' }
        $Current = [PSCustomObject]@{ policyId = 'dpp-1'; settingsCorrect = $true; deviceGroupId = 'device-group-1'; deviceGroupProvisioningOwner = $false }
        { Invoke-CIPPBaselineDevicePrepProfile -Remediate $Remediate -TenantFilter $script:Tenant -Current $Current } | Should -Not -Throw
        Should -Invoke New-GraphPostRequest -Times 1 -Exactly -ParameterFilter { $uri -like '*/owners/$ref' }
        Should -Invoke Write-LogMessage -Times 0 -Exactly -ParameterFilter { $Sev -eq 'Error' }
    }

    It 'an owner graded present is not re-posted' {
        Mock Get-CIPPIntuneAssignmentTarget { [PSCustomObject]@{ Targets = @(); Unsupported = $null } }
        Mock New-GraphGetRequest { @([PSCustomObject]@{ id = 'device-group-1'; displayName = 'DPP Devices' }) }
        Mock New-GraphPostRequest { }
        $Remediate = [PSCustomObject]@{ profileName = 'CIPP Device Prep'; assignTo = 'none'; deviceGroupName = 'DPP Devices' }
        $Current = [PSCustomObject]@{ policyId = 'dpp-1'; settingsCorrect = $true; deviceGroupId = 'device-group-1'; deviceGroupProvisioningOwner = $true }
        Invoke-CIPPBaselineDevicePrepProfile -Remediate $Remediate -TenantFilter $script:Tenant -Current $Current
        Should -Invoke New-GraphPostRequest -Times 0 -Exactly
    }

    It 'MULTIPLE matching groups warn and resolve to the same group in hook and executor' {
        # Graph order is not guaranteed; the exact-name match must win over the first row.
        Mock New-CIPPDbRequest { @($script:DppPolicy | ConvertTo-Cached) }
        Mock Compare-CIPPIntuneAssignments { [PSCustomObject]@{ Unknown = $true } }
        Mock Get-CIPPAzDataTableEntity { }
        Mock Add-CIPPAzDataTableEntity { }
        Mock Write-LogMessage { }
        Mock New-GraphGetRequest { @([PSCustomObject]@{ id = 'g-b'; displayName = 'DPP Devices Old' }, [PSCustomObject]@{ id = 'g-a'; displayName = 'DPP Devices' }) }
        Mock New-GraphGetRequest -ParameterFilter { $uri -like '*/owners*' } { @([PSCustomObject]@{ id = 'sp-1'; appId = 'f1346770-5b25-470b-88bd-d5744ab7952c' }) }
        Mock New-GraphPostRequest { [PSCustomObject]@{ enrollmentTimeDeviceMembershipTargets = @() } }
        $Item = [PSCustomObject]@{ Variables = [PSCustomObject]@{ ProfileName = 'CIPP Device Prep'; CustomErrorMessage = 'msg'; DeviceGroupName = 'DPP Devices'; AssignTo = 'none' } }
        $Prepared = Get-CIPPBaselineDevicePrepProfileState -Item $Item -TenantFilter $script:Tenant
        $Prepared.Expected.deviceGroupId | Should -Be 'g-a'
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $Sev -eq 'Warning' -and $message -like "*Multiple groups*'DPP Devices' (g-a)*" }

        Mock Get-CIPPIntuneAssignmentTarget { [PSCustomObject]@{ Targets = @(); Unsupported = $null } }
        Mock New-GraphPostRequest { [PSCustomObject]@{ validationSucceeded = $true } }
        Invoke-CIPPBaselineDevicePrepProfile -Remediate ([PSCustomObject]@{ profileName = 'CIPP Device Prep'; assignTo = 'none'; deviceGroupName = 'DPP Devices' }) -TenantFilter $script:Tenant -Current $Prepared.Current
        Should -Invoke New-GraphPostRequest -Times 1 -Exactly -ParameterFilter {
            $uri -like '*setEnrollmentTimeDeviceMembershipTarget' -and ($body | ConvertFrom-Json).enrollmentTimeDeviceMembershipTargets[0].targetId -eq 'g-a'
        }
        Should -Invoke Write-LogMessage -Times 2 -Exactly -ParameterFilter { $Sev -eq 'Warning' -and $message -like '*Multiple groups*' }
    }

    It 'repairs ONLY what drifted: a wrong group does not re-post a correct assignment' {
        Mock Get-CIPPIntuneAssignmentTarget { [PSCustomObject]@{ Targets = @(@{ '@odata.type' = '#microsoft.graph.groupAssignmentTarget'; groupId = 'g2' }); Unsupported = $null } }
        Mock New-GraphGetRequest { @([PSCustomObject]@{ id = 'device-group-1'; displayName = 'DPP Devices' }) }
        Mock New-GraphPostRequest { [PSCustomObject]@{ validationSucceeded = $true } }
        Mock Add-CIPPAzDataTableEntity { }
        $Remediate = [PSCustomObject]@{ profileName = 'CIPP Device Prep'; assignTo = 'AllDevicesAndUsers'; deviceGroupName = 'DPP Devices' }
        $Current = [PSCustomObject]@{ policyId = 'dpp-1'; settingsCorrect = $true; isAssigned = $true; deviceGroupId = '' }
        Invoke-CIPPBaselineDevicePrepProfile -Remediate $Remediate -TenantFilter $script:Tenant -Current $Current
        Should -Invoke New-GraphPostRequest -Times 1 -Exactly
        Should -Invoke New-GraphPostRequest -Times 1 -Exactly -ParameterFilter { $uri -like '*setEnrollmentTimeDeviceMembershipTarget' }
    }

    It 'repairs ONLY what drifted: a wrong assignment does not re-apply a correct group' {
        Mock Get-CIPPIntuneAssignmentTarget { [PSCustomObject]@{ Targets = @(@{ '@odata.type' = '#microsoft.graph.groupAssignmentTarget'; groupId = 'g2' }); Unsupported = $null } }
        Mock New-GraphGetRequest { @([PSCustomObject]@{ id = 'device-group-1'; displayName = 'DPP Devices' }) }
        Mock New-GraphPostRequest { [PSCustomObject]@{ validationSucceeded = $true } }
        Mock Add-CIPPAzDataTableEntity { }
        $Remediate = [PSCustomObject]@{ profileName = 'CIPP Device Prep'; assignTo = 'AllDevicesAndUsers'; deviceGroupName = 'DPP Devices' }
        $Current = [PSCustomObject]@{ policyId = 'dpp-1'; settingsCorrect = $true; isAssigned = $false; deviceGroupId = 'device-group-1' }
        Invoke-CIPPBaselineDevicePrepProfile -Remediate $Remediate -TenantFilter $script:Tenant -Current $Current
        Should -Invoke New-GraphPostRequest -Times 1 -Exactly
        Should -Invoke New-GraphPostRequest -Times 1 -Exactly -ParameterFilter { $uri -like "*configurationPolicies('dpp-1')/assign" }
    }

    It 'the repair-in-place branch APPLIES the device group, which /assign never does' {
        Mock Get-CIPPIntuneAssignmentTarget { [PSCustomObject]@{ Targets = @(); Unsupported = $null } }
        Mock New-GraphGetRequest { @([PSCustomObject]@{ id = 'device-group-1'; displayName = 'DPP Devices' }) }
        Mock New-GraphPostRequest { [PSCustomObject]@{ validationSucceeded = $true } }
        Mock Add-CIPPAzDataTableEntity { }
        $Remediate = [PSCustomObject]@{ profileName = 'CIPP Device Prep'; assignTo = 'none'; deviceGroupName = 'DPP Devices' }
        Invoke-CIPPBaselineDevicePrepProfile -Remediate $Remediate -TenantFilter $script:Tenant -Current ([PSCustomObject]@{ policyId = 'dpp-1'; settingsCorrect = $true })
        Should -Invoke New-GraphPostRequest -Times 1 -Exactly
        Should -Invoke New-GraphPostRequest -Times 1 -Exactly -ParameterFilter {
            $uri -like "*configurationPolicies('dpp-1')/setEnrollmentTimeDeviceMembershipTarget" -and
            ($body | ConvertFrom-Json).enrollmentTimeDeviceMembershipTargets[0].targetId -eq 'device-group-1'
        }
    }

    It 'the recreate branch applies the device group to the NEW policy and re-markers it' {
        Mock Get-CIPPIntuneAssignmentTarget { [PSCustomObject]@{ Targets = @(); Unsupported = $null } }
        Mock New-GraphGetRequest { @([PSCustomObject]@{ id = 'device-group-1'; displayName = 'DPP Devices' }) }
        Mock New-GraphPostRequest { [PSCustomObject]@{ id = 'dpp-new'; validationSucceeded = $true } }
        Mock Add-CIPPAzDataTableEntity { }
        Mock Remove-AzDataTableEntity { }
        Mock Get-CIPPAzDataTableEntity { }
        Mock Get-CIPPAzDataTableEntity { [PSCustomObject]@{ PartitionKey = $script:Tenant; RowKey = 'dpp-1'; GroupId = 'device-group-1' } } -ParameterFilter { $Filter -like "*RowKey eq 'dpp-1'" }
        $Remediate = [PSCustomObject]@{ profileName = 'CIPP Device Prep'; assignTo = 'none'; deviceGroupName = 'DPP Devices'; timeout = 90 }
        Invoke-CIPPBaselineDevicePrepProfile -Remediate $Remediate -TenantFilter $script:Tenant -Current ([PSCustomObject]@{ policyId = 'dpp-1'; settingsCorrect = $false })
        Should -Invoke New-GraphPostRequest -Times 1 -Exactly -ParameterFilter {
            $uri -like "*configurationPolicies('dpp-new')/setEnrollmentTimeDeviceMembershipTarget" -and
            ($body | ConvertFrom-Json).enrollmentTimeDeviceMembershipTargets[0].targetId -eq 'device-group-1'
        }
        # The old id is gone, so its marker must not outlive it.
        Should -Invoke Remove-AzDataTableEntity -Times 1 -Exactly -ParameterFilter { $Entity.RowKey -eq 'dpp-1' }
        Should -Invoke Add-CIPPAzDataTableEntity -Times 1 -Exactly -ParameterFilter { $Entity.RowKey -eq 'dpp-new' -and $Entity.GroupId -eq 'device-group-1' }
    }

    It 'repairs a wrong assignment IN PLACE - no delete, no recreate' {
        Mock Get-CIPPIntuneAssignmentTarget { [PSCustomObject]@{ Targets = @(@{ '@odata.type' = '#microsoft.graph.groupAssignmentTarget'; groupId = 'g2' }); Unsupported = $null } }
        Mock New-GraphPostRequest { }
        Mock New-GraphGetRequest { @() }
        $Remediate = [PSCustomObject]@{ profileName = 'CIPP Device Prep'; assignTo = 'AllDevicesAndUsers' }
        Invoke-CIPPBaselineDevicePrepProfile -Remediate $Remediate -TenantFilter $script:Tenant -Current ([PSCustomObject]@{ policyId = 'dpp-1'; settingsCorrect = $true })
        Should -Invoke New-GraphPostRequest -Times 1 -Exactly
        Should -Invoke New-GraphPostRequest -Times 1 -Exactly -ParameterFilter { $uri -like "*configurationPolicies('dpp-1')/assign" -and $type -eq 'POST' }
    }

    It 'drifted settings delete and recreate with the classic''s policy body' {
        Mock Get-CIPPIntuneAssignmentTarget { [PSCustomObject]@{ Targets = @(); Unsupported = $null } }
        Mock New-GraphGetRequest { @() }
        Mock New-GraphPostRequest { [PSCustomObject]@{ id = 'dpp-new' } }
        $Remediate = [PSCustomObject]@{ profileName = 'CIPP Device Prep'; assignTo = 'none'; timeout = 90 }
        Invoke-CIPPBaselineDevicePrepProfile -Remediate $Remediate -TenantFilter $script:Tenant -Current ([PSCustomObject]@{ policyId = 'dpp-1'; settingsCorrect = $false })
        Should -Invoke New-GraphPostRequest -Times 1 -Exactly -ParameterFilter { $type -eq 'DELETE' }
        Should -Invoke New-GraphPostRequest -Times 1 -Exactly -ParameterFilter {
            $type -eq 'POST' -and $uri -like '*configurationPolicies' -and ($body | ConvertFrom-Json).templateReference.templateId -eq '80d33118-b7b4-40d8-b15f-81be745e053f_1'
        }
    }
}

Describe 'Get-CIPPBaselineDeployCheckChromeExtensionState' {
    It 'grades presence of the Win32 app from the mobile apps cache' {
        Mock New-CIPPDbRequest { @(@{ id = 'app-1'; displayName = 'Check by CyberDrain - Browser Extension'; description = 'x [cfg:AAAABBBBCCCCDDDD]' } | ConvertTo-Cached) }
        $Prepared = Get-CIPPBaselineDeployCheckChromeExtensionState -Item ([PSCustomObject]@{ Variables = [PSCustomObject]@{} }) -TenantFilter $script:Tenant
        (Get-Verdict -Expected $Prepared.Expected -Current $Prepared.Current).Count | Should -Be 0
    }

    It 'the fingerprint gate SKIPS the redeploy when the config hash is unchanged' {
        # Compute the hash the executor would produce for these settings by letting it run
        # once against a non-matching app, capturing the description it deploys.
        Mock Get-CIPPAzDataTableEntity { [PSCustomObject]@{ Value = 'cipp.example.com' } }
        Mock New-GraphGetRequest { @() }
        Mock New-GraphBulkRequest { @() }
        Mock New-GraphPostRequest { }
        $script:DeployedDescription = $null
        Mock Add-CIPPW32ScriptApplication { $script:DeployedDescription = $Properties.description; [PSCustomObject]@{ Id = 'new-app' } }
        Mock Set-CIPPAssignedApplication { }
        Mock Start-Sleep { }
        $Remediate = [PSCustomObject]@{ showNotifications = $true; assignTo = 'AllDevices' }
        Invoke-CIPPBaselineDeployCheckChromeExtension -Remediate $Remediate -TenantFilter $script:Tenant -Current $null
        Should -Invoke Add-CIPPW32ScriptApplication -Times 1 -Exactly
        $script:DeployedDescription | Should -Match '\[cfg:[0-9A-Fa-f]{16}\]'

        # Second run: the live app read returns the app with the SAME fingerprint - no
        # delete, no redeploy.
        Mock New-GraphGetRequest {
            if ($uri -like '*mobileApps*') { @([PSCustomObject]@{ id = 'app-1'; displayName = 'Check by CyberDrain - Browser Extension'; description = $script:DeployedDescription; '@odata.type' = '#microsoft.graph.win32LobApp' }) }
            else { @() }
        }
        $Skipped = Invoke-CIPPBaselineDeployCheckChromeExtension -Remediate $Remediate -TenantFilter $script:Tenant -Current $null
        Should -Invoke Add-CIPPW32ScriptApplication -Times 1 -Exactly
        Should -Invoke New-GraphPostRequest -Times 0 -Exactly -ParameterFilter { $type -eq 'DELETE' }
        # The engine records this run as Compliant only if the executor says nothing changed.
        $Skipped.Changed | Should -Be $false

        # Third run: same fingerprint but the app has no assignments (an earlier assignment
        # failed) - assign it again instead of skipping it as compliant. Nothing is deleted.
        Mock New-GraphGetRequest {
            if ($uri -like '*/assignments') { @() }
            elseif ($uri -like '*mobileApps*') { @([PSCustomObject]@{ id = 'app-1'; displayName = 'Check by CyberDrain - Browser Extension'; description = $script:DeployedDescription; '@odata.type' = '#microsoft.graph.win32LobApp' }) }
            else { @() }
        }
        $Assigned = Invoke-CIPPBaselineDeployCheckChromeExtension -Remediate $Remediate -TenantFilter $script:Tenant -Current $null
        Should -Invoke Set-CIPPAssignedApplication -Times 1 -Exactly -ParameterFilter { $ApplicationId -eq 'app-1' -and $GroupName -eq 'AllDevices' }
        Should -Invoke Add-CIPPW32ScriptApplication -Times 1 -Exactly
        Should -Invoke New-GraphPostRequest -Times 0 -Exactly -ParameterFilter { $type -eq 'DELETE' }
        $Assigned.Changed | Should -Not -Be $false
    }
}

Describe 'Get-CIPPBaselineAppDeployState' {
    It 'copy mode accepts an app present by appId OR applicationTemplateId' {
        Mock New-CIPPDbRequest { @(
                (@{ appId = 'aaa'; displayName = 'App A' } | ConvertTo-Cached)
                (@{ appId = 'zzz'; applicationTemplateId = 'bbb'; displayName = 'App B' } | ConvertTo-Cached)
            ) }
        $Item = [PSCustomObject]@{ Variables = [PSCustomObject]@{ mode = 'copy'; appids = 'aaa, bbb' } }
        $Prepared = Get-CIPPBaselineAppDeployState -Item $Item -TenantFilter $script:Tenant
        (Get-Verdict -Expected $Prepared.Expected -Current $Prepared.Current).Count | Should -Be 0
    }

    It 'template mode resolves each template to its type-specific identity' {
        Mock New-CIPPDbRequest { @((@{ appId = 'ent-1'; displayName = 'SomethingElse' } | ConvertTo-Cached)) }
        Mock Get-CIPPAzDataTableEntity {
            if ($Filter -like "*'t-manifest'") { [PSCustomObject]@{ JSON = '{"AppType":"ApplicationManifest","AppName":"Manifest App"}' } }
            else { [PSCustomObject]@{ JSON = '{"AppType":"EnterpriseApp","AppId":"ent-1","AppName":"Enterprise App"}' } }
        }
        $Item = [PSCustomObject]@{ Variables = [PSCustomObject]@{ mode = [PSCustomObject]@{ value = 'template' }; templateIds = @([PSCustomObject]@{ value = 't-manifest' }, [PSCustomObject]@{ value = 't-ent' }) } }
        $Prepared = Get-CIPPBaselineAppDeployState -Item $Item -TenantFilter $script:Tenant
        @($Prepared.Current.missingApps) | Should -Contain 'Manifest App'
        @($Prepared.Current.missingApps) | Should -Not -Contain 'Enterprise App'
    }

    It 'template mode grades directory roles not held tenant-wide by the enterprise app' {
        Mock New-CIPPDbRequest -ParameterFilter { $Type -eq 'ServicePrincipals' } -MockWith { @((@{ id = 'sp-1'; appId = 'ent-1'; displayName = 'Enterprise App' } | ConvertTo-Cached)) }
        Mock New-CIPPDbRequest -ParameterFilter { $Type -eq 'RoleAssignments' } -MockWith { @(
                (@{ principalId = 'sp-1'; roleDefinitionId = 'role-held'; directoryScopeId = '/' } | ConvertTo-Cached)
                (@{ principalId = 'sp-1'; roleDefinitionId = 'role-au'; directoryScopeId = '/administrativeUnits/au-1' } | ConvertTo-Cached)
                (@{ principalId = 'sp-other'; roleDefinitionId = 'role-other'; directoryScopeId = '/' } | ConvertTo-Cached)
            ) }
        Mock Get-CIPPAzDataTableEntity { [PSCustomObject]@{ JSON = '{"AppType":"EnterpriseApp","AppId":"ent-1","AppName":"Enterprise App","DirectoryRoles":[{"label":"Held","value":"role-held"},{"label":"AU only","value":"role-au"},{"label":"Other","value":"role-other"}]}' } }
        $Item = [PSCustomObject]@{ Variables = [PSCustomObject]@{ mode = 'template'; templateIds = @([PSCustomObject]@{ value = 't-ent' }) } }

        $Prepared = Get-CIPPBaselineAppDeployState -Item $Item -TenantFilter $script:Tenant

        @($Prepared.Expected.missingRoles).Count | Should -Be 0
        $Prepared.Expected.PSObject.Properties.Name | Should -Contain 'missingRoles'
        @($Prepared.Current.missingRoles) | Should -Be @('AU only', 'Other')
        (Get-Verdict -Expected $Prepared.Expected -Current $Prepared.Current).Count | Should -BeGreaterThan 0
    }

    It 'template mode reports every role missing when the enterprise app is not there yet' {
        Mock New-CIPPDbRequest -ParameterFilter { $Type -eq 'ServicePrincipals' } -MockWith { @((@{ id = 'sp-9'; appId = 'unrelated'; displayName = 'Other' } | ConvertTo-Cached)) }
        Mock New-CIPPDbRequest -ParameterFilter { $Type -eq 'RoleAssignments' } -MockWith { @((@{ principalId = 'sp-9'; roleDefinitionId = 'role-held'; directoryScopeId = '/' } | ConvertTo-Cached)) }
        Mock Get-CIPPAzDataTableEntity { [PSCustomObject]@{ JSON = '{"AppType":"EnterpriseApp","AppId":"ent-1","AppName":"Enterprise App","DirectoryRoles":[{"label":"Held","value":"role-held"}]}' } }
        $Item = [PSCustomObject]@{ Variables = [PSCustomObject]@{ mode = 'template'; templateIds = @([PSCustomObject]@{ value = 't-ent' }) } }

        $Prepared = Get-CIPPBaselineAppDeployState -Item $Item -TenantFilter $script:Tenant

        @($Prepared.Current.missingRoles) | Should -Be @('Held')
    }

    It 'template mode grades no roles, and reads no role cache, when the template has none' {
        Mock New-CIPPDbRequest { @((@{ id = 'sp-1'; appId = 'ent-1'; displayName = 'Enterprise App' } | ConvertTo-Cached)) }
        Mock Get-CIPPAzDataTableEntity { [PSCustomObject]@{ JSON = '{"AppType":"EnterpriseApp","AppId":"ent-1","AppName":"Enterprise App"}' } }
        $Item = [PSCustomObject]@{ Variables = [PSCustomObject]@{ mode = 'template'; templateIds = @([PSCustomObject]@{ value = 't-ent' }) } }

        $Prepared = Get-CIPPBaselineAppDeployState -Item $Item -TenantFilter $script:Tenant

        $Prepared.Expected.PSObject.Properties.Name | Should -Not -Contain 'missingRoles'
        Should -Invoke New-CIPPDbRequest -Times 0 -Exactly -ParameterFilter { $Type -eq 'RoleAssignments' }
    }

    It 'template mode never grades roles stored on a manifest template' {
        Mock New-CIPPDbRequest { @((@{ id = 'sp-1'; appId = 'x'; displayName = 'Manifest App' } | ConvertTo-Cached)) }
        Mock Get-CIPPAzDataTableEntity { [PSCustomObject]@{ JSON = '{"AppType":"ApplicationManifest","AppName":"Manifest App","DirectoryRoles":[{"label":"Held","value":"role-held"}]}' } }
        $Item = [PSCustomObject]@{ Variables = [PSCustomObject]@{ mode = 'template'; templateIds = @([PSCustomObject]@{ value = 't-man' }) } }

        $Prepared = Get-CIPPBaselineAppDeployState -Item $Item -TenantFilter $script:Tenant

        $Prepared.Expected.PSObject.Properties.Name | Should -Not -Contain 'missingRoles'
    }

    It 'template mode remediation assigns the roles to the <Case> service principal' -ForEach @(
        @{ Case = 'cached'; Cached = $true; SpId = 'sp-cached' }
        @{ Case = 'newly created'; Cached = $false; SpId = 'sp-new' }
    ) {
        $script:CachedSp = $Cached
        Mock New-CIPPDbRequest { if ($script:CachedSp) { @((@{ id = 'sp-cached'; appId = 'ent-1'; displayName = 'Enterprise App' } | ConvertTo-Cached)) } }
        Mock New-GraphPostRequest { [PSCustomObject]@{ id = 'sp-new'; appId = 'ent-1' } }
        Mock Add-CIPPServicePrincipalDirectoryRole
        Mock Get-CIPPAzDataTableEntity { [PSCustomObject]@{ JSON = '{"AppType":"EnterpriseApp","AppId":"ent-1","AppName":"Enterprise App","DirectoryRoles":[{"label":"Exchange Administrator","value":"29232cdf-9323-42fd-ade2-1d097af3e4de"}]}' } }

        Invoke-CIPPBaselineAppDeploy -Remediate ([PSCustomObject]@{ mode = 'template'; templateIds = @([PSCustomObject]@{ value = 't-ent' }) }) -TenantFilter $script:Tenant -Current $null

        Should -Invoke New-GraphPostRequest -Times ($Cached ? 0 : 1) -Exactly
        Should -Invoke Add-CIPPServicePrincipalDirectoryRole -Times 1 -Exactly -ParameterFilter {
            $TenantFilter -eq $script:Tenant -and $ServicePrincipalId -eq $SpId -and "$RoleDefinitionIds" -eq '29232cdf-9323-42fd-ade2-1d097af3e4de'
        }
    }

    It 'copy mode remediation copies each configured app and continues past failures' {
        Mock New-CIPPDbRequest { @((@{ appId = 'aaa'; displayName = 'App A' } | ConvertTo-Cached)) }
        Mock New-CIPPApplicationCopy { if ($App -eq 'aaa') { throw 'boom' } }
        Invoke-CIPPBaselineAppDeploy -Remediate ([PSCustomObject]@{ mode = 'copy'; appids = 'aaa,bbb' }) -TenantFilter $script:Tenant -Current $null
        Should -Invoke New-CIPPApplicationCopy -Times 2 -Exactly
    }

    It 'template mode fails the run only when every template fails' {
        Mock New-CIPPDbRequest { @() }
        Mock New-GraphPostRequest { [PSCustomObject]@{ id = 'sp-new'; appId = 'ent-1' } }
        Mock Get-CIPPAzDataTableEntity { if ($Filter -match "RowKey eq 't-ent'") { [PSCustomObject]@{ JSON = '{"AppType":"EnterpriseApp","AppId":"ent-1","AppName":"Enterprise App"}' } } }

        { Invoke-CIPPBaselineAppDeploy -Remediate ([PSCustomObject]@{ mode = 'template'; templateIds = @('t-gone') }) -TenantFilter $script:Tenant -Current $null } |
            Should -Throw '*t-gone*was not found*'
        { Invoke-CIPPBaselineAppDeploy -Remediate ([PSCustomObject]@{ mode = 'template'; templateIds = @('t-gone', 't-ent') }) -TenantFilter $script:Tenant -Current $null } |
            Should -Not -Throw
    }
}

Describe 'Defender policy assignment to groups: <Name>' -ForEach @(
    @{ Name = 'DefenderAVPolicy'; Policy = 'Default AV Policy'; Settings = @{ ScanArchives = $true } }
    @{ Name = 'DefenderASRPolicy'; Policy = 'ASR Default rules'; Settings = @{ Mode = 'block'; BlockPSExec = $true } }
    @{ Name = 'DefenderEDRPolicy'; Policy = 'EDR Configuration'; Settings = @{ Config = $true; SampleSharing = $true } }
    @{ Name = 'DefenderExclusionPolicy'; Policy = 'Default AV Exclusion Policy'; Settings = @{ excludedPaths = 'C:\Data' } }
) {
    BeforeAll {
        foreach ($Writer in 'AV', 'ASR', 'EDR', 'Exclusion') { . (Join-Path $script:RepoRoot "Modules/CIPPCore/Public/Set-CIPPDefender${Writer}Policy.ps1") }
        . (Join-Path $script:RepoRoot 'Modules/CIPPCore/Public/Set-CIPPAssignedPolicy.ps1')
        . (Join-Path $script:RepoRoot 'Modules/CIPPCore/Public/Get-CIPPIntuneAssignmentTarget.ps1')
        . (Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public/Helpers/Expand-CIPPBaselineToken.ps1')
        . (Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public/Helpers/Invoke-CIPPBaselineStandard.ps1')
        . (Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public/Helpers/Resolve-CIPPBaselineDirectoryReference.ps1')
        . (Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public/Helpers/Get-CIPPBaselineAssignmentGroupState.ps1')
        function ConvertTo-CIPPODataFilterValue { param($Value) $Value }
        function Add-CIPPBaselineHistoryEvent { }
        function Set-CIPPBaselineResult { param($Result, $Prior, $RunId, $Detail) }
        function Send-CIPPBaselineAlert { }
        function Set-CIPPDBCacheGroups { param($TenantFilter) }
        function Get-CippException { param($Exception) }

        $script:Servers = '11111111-1111-1111-1111-111111111111'
        $script:Pilot = '22222222-2222-2222-2222-222222222222'
        $script:Old = '33333333-3333-3333-3333-333333333333'
        function New-Target($Type, $GroupId, $FilterId) {
            $Aim = [ordered]@{ '@odata.type' = "#microsoft.graph.${Type}AssignmentTarget" }
            if ($GroupId) { $Aim.groupId = $GroupId }
            if ($FilterId) { $Aim.deviceAndAppManagementAssignmentFilterId = $FilterId }
            @{ target = $Aim }
        }
        function Invoke-Run {
            param([hashtable]$Assignment, [switch]$Remediate)
            $Variables = @{}
            foreach ($Set in $Settings, $Assignment) { foreach ($Key in $Set.Keys) { $Variables[$Key] = $Set[$Key] } }
            $script:Writes.Clear()
            $script:Detail = $null
            $Item = @{ TenantFilter = $script:Tenant; Standard = $Name; BaseName = $Name; Variables = $Variables; Tiers = @(); RemediateEnabled = [bool]$Remediate }
            Invoke-CIPPBaselineStandard -Item $Item -Mode 'run'
        }
        # The policy exactly as the standard creates it, then assigned as the test says
        function Set-CachedPolicy($Assignments) {
            $null = Invoke-Run -Assignment @{ AssignTo = 'none' } -Remediate
            $Cached = $script:Writes[0].Body | ConvertFrom-Json -Depth 25
            $Cached | Add-Member -NotePropertyName 'id' -NotePropertyValue 'policy-1'
            $Cached | Add-Member -NotePropertyName 'assignments' -NotePropertyValue @($Assignments | ConvertTo-Cached)
            $script:Policies = @($Cached)
        }
        function Get-SentTargets {
            @(foreach ($Sent in ($script:Writes[-1].Body | ConvertFrom-Json).assignments) { '{0} {1}' -f ($Sent.target.'@odata.type' -replace '#microsoft.graph.|AssignmentTarget'), $Sent.target.groupId }) | Sort-Object
        }
    }

    BeforeEach {
        $script:Writes = [System.Collections.Generic.List[object]]::new()
        $script:Policies = @([PSCustomObject]@{ id = 'x'; name = 'Another policy' })
        $script:PoliciesCollected = $true
        $script:GroupsCollected = [DateTimeOffset]::UtcNow.AddHours(-20)
        $script:GroupCount = 4
        $script:Groups = @(
            [PSCustomObject]@{ id = $script:Servers; displayName = 'Servers' }
            [PSCustomObject]@{ id = $script:Pilot; displayName = 'Pilot' }
            [PSCustomObject]@{ id = $script:Old; displayName = 'Twin' }
            [PSCustomObject]@{ id = '44444444-4444-4444-4444-444444444444'; displayName = 'Twin' }
        )
        Mock New-CIPPDbRequest { if ($Type -eq 'Groups') { $script:Groups } else { $script:Policies } }
        Mock Get-CIPPDbItem {
            if ($Type -eq 'Groups') { if ($script:GroupsCollected) { [PSCustomObject]@{ DataCount = $script:GroupCount; Timestamp = $script:GroupsCollected } } }
            elseif ($script:PoliciesCollected) { [PSCustomObject]@{ DataCount = 1; Timestamp = [DateTimeOffset]::UtcNow } }
        }
        Mock New-GraphPostRequest { $script:Writes.Add([PSCustomObject]@{ Uri = $uri; Type = $type; Body = $body }); @{ id = 'new-id' } }
        Mock New-GraphGetRequest { }
        Mock New-GraphBulkRequest { }
        Mock Set-CIPPDBCacheGroups { }
        Mock Set-CIPPBaselineResult { $script:Detail = $Detail }
    }

    AfterEach {
        # A group is only ever read from CIPP's cache: no lookup, no collection
        Should -Invoke New-GraphBulkRequest -Times 0 -Exactly
        Should -Invoke Set-CIPPDBCacheGroups -Times 0 -Exactly
        Should -Invoke New-GraphGetRequest -Times 0 -Exactly -ParameterFilter { $uri -notlike '*/deviceManagement/configurationPolicies' }
    }

    It 'creates a missing policy with exactly the named and excluded groups' {
        $null = Invoke-Run -Assignment @{ AssignTo = @{ label = 'Custom group'; value = 'customGroup' }; customGroup = ' servers '; excludeGroup = $script:Pilot } -Remediate
        $script:Writes.Count | Should -Be 2
        $script:Writes[1].Uri | Should -BeLike "*configurationPolicies('new-id')/assign"
        Get-SentTargets | Should -Be @("exclusionGroup $script:Pilot", "group $script:Servers")
    }

    It 'grades those assignments compliant and writes nothing' {
        Set-CachedPolicy @((New-Target 'group' $script:Servers '00000000-0000-0000-0000-000000000000'), (New-Target 'exclusionGroup' $script:Pilot))
        $Result = Invoke-Run -Assignment @{ AssignTo = 'customGroup'; customGroup = 'Servers'; excludeGroup = 'Pilot' } -Remediate
        $Result.Status | Should -Be 'Compliant'
        $script:Writes.Count | Should -Be 0
    }

    It 'repairs <Case> by assigning alone, without rewriting the policy' -ForEach @(
        @{ Case = 'another group'; Held = @(@('group', '33333333-3333-3333-3333-333333333333'), @('exclusionGroup', '22222222-2222-2222-2222-222222222222')) }
        @{ Case = 'an added group'; Held = @(@('group', '11111111-1111-1111-1111-111111111111'), @('group', '33333333-3333-3333-3333-333333333333'), @('exclusionGroup', '22222222-2222-2222-2222-222222222222')) }
        @{ Case = 'a missing exclusion'; Held = @(, @('group', '11111111-1111-1111-1111-111111111111')) }
        @{ Case = 'an assignment filter'; Held = @(@('group', '11111111-1111-1111-1111-111111111111', 'f1'), @('exclusionGroup', '22222222-2222-2222-2222-222222222222')) }
    ) {
        Set-CachedPolicy @(foreach ($Entry in $Held) { New-Target @Entry })
        $null = Invoke-Run -Assignment @{ AssignTo = 'customGroup'; customGroup = 'Servers'; excludeGroup = 'Pilot' } -Remediate
        $script:Writes.Count | Should -Be 1
        $script:Writes[0].Uri | Should -BeLike "*configurationPolicies('policy-1')/assign"
        Get-SentTargets | Should -Be @("exclusionGroup $script:Pilot", "group $script:Servers")
    }

    It 'grades and keeps the excluded group beside All users and devices' {
        Set-CachedPolicy @((New-Target 'allDevices'), (New-Target 'allLicensedUsers'))
        (Invoke-Run -Assignment @{ AssignTo = 'AllDevicesAndUsers'; excludeGroup = 'Servers' }).Status | Should -Be 'Drift'
        $null = Invoke-Run -Assignment @{ AssignTo = 'AllDevicesAndUsers'; excludeGroup = 'Servers' } -Remediate
        $script:Writes.Count | Should -Be 1
        Get-SentTargets | Should -Be @('allDevices ', 'allLicensedUsers ', "exclusionGroup $script:Servers")

        $script:Policies[0].assignments = @(@((New-Target 'allDevices'), (New-Target 'allLicensedUsers'), (New-Target 'exclusionGroup' $script:Servers)) | ConvertTo-Cached)
        (Invoke-Run -Assignment @{ AssignTo = 'AllDevicesAndUsers'; excludeGroup = 'Servers' }).Status | Should -Be 'Compliant'
    }

    It 'does not use groups left behind by a sync that found none' {
        $script:GroupCount = 0
        Set-CachedPolicy @(New-Target 'group' $script:Servers)
        (Invoke-Run -Assignment @{ AssignTo = 'customGroup'; customGroup = 'Servers' } -Remediate).Status | Should -Be 'Error'
        $script:Detail | Should -BeLike "*no group named 'Servers' in CIPP's synced groups*"
        $script:Writes.Count | Should -Be 0
    }

    It 'assigns to all devices, not to a group of that name, when an imported target has spaces around it (<Case>)' -ForEach @(
        @{ Case = 'new policy'; Existing = $false }
        @{ Case = 'repair'; Existing = $true }
    ) {
        if ($Existing) { Set-CachedPolicy @(New-Target 'allDevices') }
        $null = Invoke-Run -Assignment @{ AssignTo = ' AllDevices '; excludeGroup = 'Pilot' } -Remediate
        Get-SentTargets | Should -Be @('allDevices ', "exclusionGroup $script:Pilot")
    }

    It 'changes nothing and says why when <Case>' -ForEach @(
        @{ Case = 'the group is not found'; Assignment = @{ AssignTo = 'customGroup'; customGroup = 'Servers, Laptops' }; Reason = "*no group named 'Laptops' in CIPP's synced groups; if it is new, run Sync Groups Report*" }
        @{ Case = 'the excluded group is not found'; Assignment = @{ AssignTo = 'AllDevices'; excludeGroup = 'Laptops' }; Reason = "*no group named 'Laptops'*" }
        @{ Case = 'two groups have the name'; Assignment = @{ AssignTo = 'customGroup'; customGroup = 'Twin' }; Reason = "*Group 'Twin' matches 2 groups; use its ID instead.*" }
        @{ Case = 'no group name is entered'; Assignment = @{ AssignTo = 'customGroup' }; Reason = '*no group name is entered*' }
        @{ Case = 'one group is both chosen and excluded'; Assignment = @{ AssignTo = 'customGroup'; customGroup = 'Servers, Pilot'; excludeGroup = 'pilot' }; Reason = '*same group is both chosen and excluded: Pilot. Remove it*' }
    ) {
        Set-CachedPolicy @(New-Target 'group' $script:Old)
        $Result = Invoke-Run -Assignment $Assignment -Remediate
        $Result.Status | Should -Be 'Error'
        $script:Detail | Should -BeLike $Reason
        $script:Writes.Count | Should -Be 0
    }

    It 'changes nothing when the synced groups are <Case>' -ForEach @(
        @{ Case = 'missing'; Collected = $null }
        @{ Case = 'more than 48 hours old'; Collected = [DateTimeOffset]::UtcNow.AddHours(-49) }
    ) {
        Set-CachedPolicy @(New-Target 'group' $script:Old)
        $script:GroupsCollected = $Collected
        $Result = Invoke-Run -Assignment @{ AssignTo = 'customGroup'; customGroup = 'Servers' } -Remediate
        $Result.Status | Should -Be 'Error'
        $script:Detail | Should -BeLike '*synced groups are missing or more than 48 hours old; run Sync Groups Report*'
        $script:Writes.Count | Should -Be 0
    }

    It 'writes nothing when groups are configured and the policies could not be read' {
        $script:Policies = @()
        $script:PoliciesCollected = $false
        $Result = Invoke-Run -Assignment @{ AssignTo = 'AllDevices'; excludeGroup = 'Servers' } -Remediate
        $Result.Outcome | Should -Be 'Error'
        $script:Detail | Should -BeLike '*the groups were not checked. Nothing was changed.*'
        $script:Writes.Count | Should -Be 0
    }

    It 'leaves a baseline without the new settings as it was' {
        $null = Invoke-Run -Assignment @{ AssignTo = 'AllDevices' } -Remediate
        $script:Writes.Count | Should -Be 2
        $script:Writes[1].Body | Should -BeExactly '{"assignments":[{"id":"","target":{"@odata.type":"#microsoft.graph.AllDevicesAssignmentTarget"}}]}'
        Set-CachedPolicy @(New-Target 'group' $script:Old)
        $null = Invoke-Run -Assignment @{ AssignTo = 'AllDevices' } -Remediate
        $script:Writes.Count | Should -Be 1
        Get-SentTargets | Should -Be @('allDevices ')
        Should -Invoke New-CIPPDbRequest -Times 0 -Exactly -ParameterFilter { $Type -eq 'Groups' }
        Should -Invoke Get-CIPPDbItem -Times 0 -Exactly -ParameterFilter { $Type -eq 'Groups' }
    }
}
