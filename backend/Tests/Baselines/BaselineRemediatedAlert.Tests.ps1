# A "fixed automatically" alert is only true when the row was graded non-compliant before the write. Standards that
# rewrite on every run (checkBeforeRun: false) must not raise it for the routine rewrite after an Error run. The real
# engine, prepare hooks, executors and deploy helpers of the label and retention template standards; only storage and
# the Microsoft calls are mocked.

BeforeAll {
    $script:Root = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    function Write-LogMessage { param($API, $tenant, $message, $Sev, $LogData, $headers) }
    function Set-CippBaselineRunContext { param($RunId) }
    function Get-CIPPBaselineDefinition { param($Name) }
    function Get-CippTable { param($tablename) @{ TableName = $tablename } }
    function ConvertTo-CIPPODataFilterValue { param($Value, $Type) "$Value" -replace "'", "''" }
    function Get-CIPPAzDataTableEntity { param($TableName, $Filter, $Property) }
    function Add-CIPPAzDataTableEntity { param($TableName, $Entity, [switch]$Force) }
    function Remove-CIPPAzDataTableEntity { param($TableName, $Entity, [switch]$Force) }
    function Add-CIPPBaselineHistoryEvent { param($TenantFilter, $Standard, $Mode, $TriggeredBy, $Outcome, $Detail, $RunId, $Remediated) }
    function Set-CIPPBaselineResult { param($Result, $Prior, $RunId, $Detail) }
    function Send-CIPPBaselineAlert { param($Result) }
    function New-CIPPDbRequest { param($TenantFilter, $Type, $Fields) }
    function Get-CIPPDbItem { param($TenantFilter, $Type, [switch]$CountsOnly) }
    function Get-CIPPTextReplacement { param($TenantFilter, $Text, [switch]$EscapeForJson) $Text }
    function Get-CIPPTenantCapabilities { param($TenantFilter) }
    function Wait-CIPPBaselineCacheReady { param($TenantFilter, $Definition, $RunId) $false }
    function Get-CippException { param($Exception) [PSCustomObject]@{ NormalizedError = "$($Exception.Exception.Message)" } }
    function Test-CIPPStandardLicense { param($StandardName, $TenantFilter, $Preset, [switch]$SkipLog) $true }
    function New-ExoRequest { [CmdletBinding()] param($tenantid, $cmdlet, $cmdParams, [switch]$Compliance, [switch]$AsApp, $useSystemMailbox, $Select) }

    $Core = Join-Path $script:Root 'Modules/CIPPCore/Public'
    $Base = Join-Path $script:Root 'Modules/CIPPBaselines/Public'
    foreach ($File in @(
            "$Core/Get-CIPPIntuneCompareExclusions.ps1", "$Core/Compare-CIPPIntuneObject.ps1",
            "$Core/Get-CIPPSensitivityLabelField.ps1", "$Core/ConvertTo-CIPPSensitivityLabelRights.ps1",
            "$Core/ConvertTo-CIPPSensitivityLabelParams.ps1", "$Core/Format-CIPPCompliancePolicyParams.ps1",
            "$Core/ConvertTo-CIPPComplianceSetParams.ps1", "$Core/ConvertTo-CIPPExoHashtable.ps1",
            "$Core/Set-CIPPSensitivityLabel.ps1", "$Core/Set-CIPPRetentionCompliancePolicy.ps1",
            "$Base/Helpers/Get-CIPPBaselineCommand.ps1", "$Base/Helpers/Expand-CIPPBaselineToken.ps1",
            "$Base/Helpers/Get-CIPPBaselineCacheRows.ps1", "$Base/Helpers/Test-CIPPBaselineCacheCollected.ps1",
            "$Base/Helpers/Invoke-CIPPBaselineStandard.ps1",
            "$Base/PrepareHooks/Get-CIPPBaselineSensitivityLabelTemplateState.ps1",
            "$Base/PrepareHooks/Get-CIPPBaselineRetentionCompliancePolicyTemplateState.ps1",
            "$Base/Executors/Invoke-CIPPBaselineSensitivityLabelTemplate.ps1",
            "$Base/Executors/Invoke-CIPPBaselineRetentionCompliancePolicyTemplate.ps1"
        )) { . $File }

    $script:Tenant = 'contoso.onmicrosoft.com'
    $script:Standards = @{
        SensitivityLabelTemplate          = @{
            Variable = 'sensitivityLabelTemplate'; Template = '{"Name":"Confidential","DisplayName":"Confidential","ContentType":"File, Email","Tooltip":"Client data"}'
            Cache = 'ExoLabels'; Rows = @([PSCustomObject]@{ Name = 'Confidential'; DisplayName = 'Confidential' })
        }
        RetentionCompliancePolicyTemplate = @{
            Variable = 'retentionCompliancePolicyTemplate'; Template = '{"Name":"7 Year Retention","ExchangeLocation":"All","RuleParams":{"RetentionDuration":2555,"RetentionComplianceAction":"Keep"}}'
            Cache = 'ComplianceRetentionPolicies'; Rows = @([PSCustomObject]@{ Name = '7 Year Retention' })
        }
    }
}

Describe '<Standard>: a scheduled run after an Error run, when nothing in the tenant changed' -ForEach @(
    @{ Standard = 'SensitivityLabelTemplate' }
    @{ Standard = 'RetentionCompliancePolicyTemplate' }
) {
    BeforeAll {
        $script:S = $script:Standards[$Standard]; $S = $script:S
        $script:Definition = Get-Content (Join-Path $script:Root "Config/BaselineStandards/Templates/$Standard.json") -Raw | ConvertFrom-Json
        $script:Item = @{
            TenantFilter = $script:Tenant; Standard = $Standard; BaseName = $Standard
            Variables = [PSCustomObject]@{ $S.Variable = 'tpl-1' }; Tiers = @()
            AlertEnabled = $true; AlertOnRemediate = $true; RemediateEnabled = $true
        }
        $script:Writes = [System.Collections.Generic.List[string]]::new()
        $script:Prior = $null
        $script:TemplateGone = $false
        $script:Results = [ordered]@{}

        Mock Get-CIPPBaselineDefinition { $script:Definition }
        Mock Get-CIPPAzDataTableEntity {
            if ($TableName -eq 'BaselineAlignment') { return @($script:Prior | Where-Object { $_ }) }
            if ($TableName -eq 'templates' -and -not $script:TemplateGone) { return [PSCustomObject]@{ RowKey = 'tpl-1'; JSON = $script:S.Template } }
        }
        Mock New-CIPPDbRequest { $script:S.Rows }
        Mock Get-CIPPDbItem { [PSCustomObject]@{ RowKey = "$($script:S.Cache)-Count"; DataCount = 1; Timestamp = [datetimeoffset]::UtcNow } }
        Mock New-ExoRequest {
            switch ($cmdlet) {
                'Get-Label' { return @([PSCustomObject]@{ Name = 'Confidential'; DisplayName = 'Confidential'; Guid = 'g-1'; ImmutableId = 'g-1' }) }
                'Get-LabelPolicy' { return @() }
                'Get-RetentionCompliancePolicy' { return @([PSCustomObject]@{ Name = '7 Year Retention'; Guid = 'p-1' }) }
                'Get-RetentionComplianceRule' { return @([PSCustomObject]@{ Name = '7 Year Retention Rule'; Policy = 'p-1' }) }
                default { $script:Writes.Add($cmdlet) }
            }
        }
        Mock Set-CIPPBaselineResult {
            $script:Prior = [PSCustomObject]@{
                RowKey = $Result.Item.Standard; Status = $Result.Status; PendingVerification = [bool]$Result.PendingVerification
                LastRun = [int64][datetimeoffset]::UtcNow.ToUnixTimeSeconds(); LastRemediated = $null
            }
        }
        Mock Send-CIPPBaselineAlert { }
        Mock Add-CIPPBaselineHistoryEvent { }
        Mock Write-LogMessage { }

        $script:Prior = [PSCustomObject]@{ RowKey = $Standard; Status = 'Compliant'; PendingVerification = $true; LastRun = 1; LastRemediated = $null }
        foreach ($Run in 'healthy', 'error', 'recovery') {
            $script:TemplateGone = $Run -eq 'error'
            $script:Writes.Clear()
            $PriorStatus = $script:Prior.Status
            $R = Invoke-CIPPBaselineStandard -Item $script:Item -Mode 'run' -TriggeredBy 'schedule'
            $script:Results[$Run] = [PSCustomObject]@{ PriorStatus = $PriorStatus; Compliant = $R.Compliant; Outcome = $R.Outcome; Status = $R.Status; AlertEvent = $R.AlertEvent; Writes = @($script:Writes) }
        }
    }

    It 'healthy run: rewrites the unchanged object, no alert' {
        $script:Results.healthy.Outcome | Should -Be 'Remediated'
        $script:Results.healthy.AlertEvent | Should -BeNullOrEmpty
        $script:Results.healthy.Writes | Should -Not -BeNullOrEmpty
    }

    It 'error run: the row turns Error and nothing is written' {
        $script:Results.error.Status | Should -Be 'Error'
        $script:Results.error.Writes | Should -BeNullOrEmpty
    }

    It 'recovery run: the same rewrite of the same object, graded compliant before the write, raises no Remediated alert' {
        $script:Results.recovery.PriorStatus | Should -Be 'Error'
        $script:Results.recovery.Writes | Should -Be $script:Results.healthy.Writes
        $script:Results.recovery.AlertEvent | Should -BeNullOrEmpty
    }
}

Describe 'Control: a label really missing after an Error run is created and alerts' {
    BeforeAll {
        $script:Definition = Get-Content (Join-Path $script:Root 'Config/BaselineStandards/Templates/SensitivityLabelTemplate.json') -Raw | ConvertFrom-Json
        $script:Item = @{
            TenantFilter = $script:Tenant; Standard = 'SensitivityLabelTemplate'; BaseName = 'SensitivityLabelTemplate'
            Variables = [PSCustomObject]@{ sensitivityLabelTemplate = 'tpl-1' }; Tiers = @()
            AlertEnabled = $true; AlertOnRemediate = $true; RemediateEnabled = $true
        }
        $script:Writes = [System.Collections.Generic.List[string]]::new()
        $script:Prior = [PSCustomObject]@{ RowKey = 'SensitivityLabelTemplate'; Status = 'Error'; PendingVerification = $false; LastRun = 1; LastRemediated = $null }
        Mock Get-CIPPBaselineDefinition { $script:Definition }
        Mock Get-CIPPAzDataTableEntity {
            if ($TableName -eq 'BaselineAlignment') { return @($script:Prior) }
            if ($TableName -eq 'templates') { return [PSCustomObject]@{ RowKey = 'tpl-1'; JSON = $script:Standards.SensitivityLabelTemplate.Template } }
        }
        Mock New-CIPPDbRequest { @([PSCustomObject]@{ Name = 'Public'; DisplayName = 'Public' }) }
        Mock Get-CIPPDbItem { [PSCustomObject]@{ RowKey = 'ExoLabels-Count'; DataCount = 1; Timestamp = [datetimeoffset]::UtcNow } }
        Mock New-ExoRequest {
            if ($cmdlet -eq 'Get-Label') { return @([PSCustomObject]@{ Name = 'Public'; DisplayName = 'Public'; Guid = 'g-0'; ImmutableId = 'g-0' }) }
            if ($cmdlet -like 'Get-*') { return @() }
            $script:Writes.Add($cmdlet)
        }
        Mock Set-CIPPBaselineResult { }
        Mock Send-CIPPBaselineAlert { }
        Mock Add-CIPPBaselineHistoryEvent { }
        Mock Write-LogMessage { }
        $script:Control = Invoke-CIPPBaselineStandard -Item $script:Item -Mode 'run' -TriggeredBy 'schedule'
    }

    It 'creates the label and raises the Remediated alert' {
        $script:Writes | Should -Contain 'New-Label'
        $script:Control.AlertEvent | Should -Be 'Remediated'
    }
}

Describe 'A standard that rewrites every run, on the run after an Error' {
    BeforeAll {
        function Invoke-CIPPBaselineTestWrite { param($Remediate, $TenantFilter, $Current) }
        $script:WriteAlways = [PSCustomObject]@{
            name = 'WriteAlways'; label = 'Write Always Standard'; requiredCapabilities = @(); variables = [PSCustomObject]@{}
            checkBeforeRun = $false; read = [PSCustomObject]@{ cacheType = 'TestCache' }
            expected = [PSCustomObject]@{ enabled = $true }; remediate = [PSCustomObject]@{ executor = 'TestWrite' }
        }
        $script:WriteItem = @{
            TenantFilter = $script:Tenant; Standard = 'WriteAlways'; BaseName = 'WriteAlways'; Variables = [PSCustomObject]@{}; Tiers = @()
            AlertEnabled = $true; AlertOnRemediate = $true; RemediateEnabled = $true
        }
        $script:DriftDiff = '[{"Property":"enabled","ExpectedValue":true,"ReceivedValue":false}]'
        function Invoke-Run {
            param($PriorStatus, $PriorDiff, [bool]$CacheEnabled)
            $script:PriorRow = if ($PriorStatus) { [PSCustomObject]@{ RowKey = 'WriteAlways'; StandardName = 'WriteAlways'; Status = $PriorStatus; Diff = $PriorDiff; LastRun = 1 } }
            $script:CacheEnabled = $CacheEnabled
            Invoke-CIPPBaselineStandard -Item $script:WriteItem -Mode 'run' -TriggeredBy 'schedule'
        }
    }
    BeforeEach {
        Mock Get-CIPPBaselineDefinition { $script:WriteAlways }
        Mock Get-CIPPAzDataTableEntity { @($script:PriorRow | Where-Object { $_ }) }
        Mock New-CIPPDbRequest { [PSCustomObject]@{ enabled = $script:CacheEnabled } }
        Mock Invoke-CIPPBaselineTestWrite { }
        Mock Set-CIPPBaselineResult { }
        Mock Send-CIPPBaselineAlert { }
        Mock Write-LogMessage { }
    }

    It 'still alerts when the row is really wrong after an Error and the run repairs it' {
        (Invoke-Run -PriorStatus 'Error' -PriorDiff '[]' -CacheEnabled $false).AlertEvent | Should -Be 'Remediated'
    }

    It 'raises no alert for the routine rewrite after a failed read, and records the same run as a healthy rewrite' {
        $Healthy = Invoke-Run -PriorStatus 'Compliant' -PriorDiff '[]' -CacheEnabled $true
        $Recovery = Invoke-Run -PriorStatus 'Error' -PriorDiff '[]' -CacheEnabled $true
        $Recovery.AlertEvent | Should -BeNullOrEmpty
        foreach ($Field in 'Outcome', 'Status', 'Compliant', 'PendingVerification', 'Remediated') { $Recovery.$Field | Should -Be $Healthy.$Field -Because $Field }
        Should -Invoke Send-CIPPBaselineAlert -Times 0 -Exactly
    }

    It 'still alerts on the rewrite after a failed write, which stored the drift it could not fix' {
        (Invoke-Run -PriorStatus 'Error' -PriorDiff $script:DriftDiff -CacheEnabled $true).AlertEvent | Should -Be 'Remediated'
    }

    It 'deliberately raises no alert for a new row whose first grade failed, then grades compliant' {
        # Nothing was ever graded wrong, so "fixed automatically" would not be provably true.
        (Invoke-Run -PriorStatus 'Error' -PriorDiff '' -CacheEnabled $true).AlertEvent | Should -BeNullOrEmpty
    }

    It 'deliberately raises no alert after an acceptance expired during a failed read, then grades compliant' {
        # The expired acceptance became Error with no stored diff (the error path), as above.
        (Invoke-Run -PriorStatus 'Error' -PriorDiff '[]' -CacheEnabled $true).AlertEvent | Should -BeNullOrEmpty
    }

    It 'keeps the alerts the maintainers pin: first sight and a prior Drift row, both graded compliant' {
        (Invoke-Run -PriorStatus $null -PriorDiff $null -CacheEnabled $true).AlertEvent | Should -Be 'Remediated'
        (Invoke-Run -PriorStatus 'Drift' -PriorDiff $script:DriftDiff -CacheEnabled $true).AlertEvent | Should -Be 'Remediated'
    }
}
