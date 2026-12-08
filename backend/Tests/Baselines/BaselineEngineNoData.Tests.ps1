# A prepare hook that returns no Current WITH a NoDataReason is saying it cannot grade. The engine
# reports that as an Error (the tenant is licensed by then) and never runs the executor against no
# data. A null Current WITHOUT a reason keeps its old meaning (create-if-missing) and still remediates.

BeforeAll {
    $script:RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    function Write-LogMessage { param($API, $tenant, $message, $Sev, $LogData) }
    function Set-CippBaselineRunContext { param($RunId) }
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
    function Get-CippException { param($Exception) }
    function Set-CIPPDBCacheOneDriveQuotas { param($TenantFilter) }
    function Get-CIPPBaselineOneDriveLicensedQuotaState { param($Item, $TenantFilter) }
    function Invoke-CIPPBaselineOneDriveLicensedQuota { param($Remediate, $TenantFilter, $Current) }

    . (Join-Path $script:RepoRoot 'Modules/CIPPCore/Public/Get-CIPPIntuneCompareExclusions.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPCore/Public/Compare-CIPPIntuneObject.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public/Helpers/Get-CIPPBaselineCommand.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public/Helpers/Expand-CIPPBaselineToken.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public/Helpers/Invoke-CIPPBaselineStandard.ps1')

    $script:Definition = Get-Content (Join-Path $script:RepoRoot 'Config/BaselineStandards/SharePoint Standards/OneDriveLicensedQuota.json') -Raw | ConvertFrom-Json
    function New-EngineItem {
        @{ TenantFilter = 'contoso.onmicrosoft.com'; Standard = 'OneDriveLicensedQuota'; BaseName = 'OneDriveLicensedQuota'; Variables = [PSCustomObject]@{}; Tiers = @(); AlertEnabled = $false; RemediateEnabled = $true }
    }
}

Describe 'Engine: a prepare hook that cannot grade' {
    BeforeEach {
        Mock Get-CIPPBaselineDefinition { $script:Definition }
        Mock Get-CIPPAzDataTableEntity { @() }
        Mock Set-CIPPBaselineResult {}
        Mock Add-CIPPBaselineHistoryEvent {}
        Mock Send-CIPPBaselineAlert {}
        Mock Write-LogMessage {}
        Mock Set-CIPPDBCacheOneDriveQuotas {}
        Mock Get-CIPPTenantCapabilities { [PSCustomObject]@{ SHAREPOINTENTERPRISE = $true } }
        Mock Invoke-CIPPBaselineOneDriveLicensedQuota {}
        Mock Get-CIPPBaselineOneDriveLicensedQuotaState { @{ Current = $null; NoDataReason = 'the Users cache has no data for this tenant' } }
    }

    It 'records an Error with the reason and never runs the executor (<Mode>)' -ForEach @(
        @{ Mode = 'run' }
        @{ Mode = 'compare' }
    ) {
        $Result = Invoke-CIPPBaselineStandard -Item (New-EngineItem) -Mode $Mode -Force

        $Result.Outcome | Should -Be 'Error'
        $Result.Status | Should -Be 'Error'
        $Result.Remediated | Should -BeFalse
        Should -Invoke Invoke-CIPPBaselineOneDriveLicensedQuota -Times 0 -Exactly
        Should -Invoke Set-CIPPBaselineResult -Times 1 -Exactly -ParameterFilter { $Detail -eq 'Error: the Users cache has no data for this tenant' }
    }

    It 're-collects the cache once before giving up when the data itself is missing' {
        Invoke-CIPPBaselineStandard -Item (New-EngineItem) -Mode 'compare' | Out-Null
        Should -Invoke Set-CIPPDBCacheOneDriveQuotas -Times 1 -Exactly
    }

    It 'does not re-collect for a configuration problem, which fresh data cannot fix' {
        Mock Get-CIPPBaselineOneDriveLicensedQuotaState { @{ Current = $null; NoDataReason = 'the selected template could not be found'; ConfigError = $true } }

        $Result = Invoke-CIPPBaselineStandard -Item (New-EngineItem) -Mode 'run' -Force

        Should -Invoke Set-CIPPDBCacheOneDriveQuotas -Times 0 -Exactly
        Should -Invoke Get-CIPPBaselineOneDriveLicensedQuotaState -Times 1 -Exactly
        $Result.Status | Should -Be 'Error'
        Should -Invoke Invoke-CIPPBaselineOneDriveLicensedQuota -Times 0 -Exactly
    }

    It 'reports a configuration problem without a reason as a settings error, not an empty cache (<Mode>)' -ForEach @(
        @{ Mode = 'run' }
        @{ Mode = 'compare' }
    ) {
        Mock Get-CIPPBaselineOneDriveLicensedQuotaState { @{ Current = $null; ConfigError = $true } }

        $Result = Invoke-CIPPBaselineStandard -Item (New-EngineItem) -Mode $Mode -Force

        $Result.Status | Should -Be 'Error'
        Should -Invoke Invoke-CIPPBaselineOneDriveLicensedQuota -Times 0 -Exactly
        Should -Invoke Set-CIPPBaselineResult -Times 1 -Exactly -ParameterFilter { $Detail -like "Error: this standard's settings*" }
    }

    It 'logs a configuration problem as an error on a normal run' {
        Mock Get-CIPPBaselineOneDriveLicensedQuotaState { @{ Current = $null; ConfigError = $true } }

        Invoke-CIPPBaselineStandard -Item (New-EngineItem) -Mode 'compare' | Out-Null

        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $Sev -eq 'Error' -and $message -like "*this standard's settings*" }
    }

    It 'writes no error log for a configuration problem when only grading' {
        Mock Get-CIPPBaselineOneDriveLicensedQuotaState { @{ Current = $null; ConfigError = $true } }

        $Result = Invoke-CIPPBaselineStandard -Item (New-EngineItem) -Mode 'compare' -GradeOnly

        $Result.Status | Should -Be 'Error'
        Should -Invoke Write-LogMessage -Times 0 -Exactly -ParameterFilter { $Sev -eq 'Error' }
        Should -Invoke Set-CIPPBaselineResult -Times 0 -Exactly
    }

    It 'keeps a null Current without a reason as create-if-missing: the executor still runs' {
        Mock Get-CIPPBaselineOneDriveLicensedQuotaState { @{ Current = $null } }

        $Result = Invoke-CIPPBaselineStandard -Item (New-EngineItem) -Mode 'run'

        Should -Invoke Invoke-CIPPBaselineOneDriveLicensedQuota -Times 1 -Exactly
        $Result.Remediated | Should -BeTrue
    }

    It 'grades normally when the hook has data' {
        Mock Get-CIPPBaselineOneDriveLicensedQuotaState { @{ Current = [PSCustomObject]@{ offenders = @(); targets = @() } } }

        $Result = Invoke-CIPPBaselineStandard -Item (New-EngineItem) -Mode 'compare'

        $Result.Status | Should -Be 'Compliant'
    }
}

Describe 'Engine: a prepare hook that throws' {
    BeforeEach {
        Mock Get-CIPPBaselineDefinition { $script:Definition }
        Mock Get-CIPPAzDataTableEntity { @() }
        Mock Set-CIPPBaselineResult {}
        Mock Add-CIPPBaselineHistoryEvent {}
        Mock Send-CIPPBaselineAlert {}
        Mock Write-LogMessage {}
        Mock Set-CIPPDBCacheOneDriveQuotas {}
        Mock Get-CIPPTenantCapabilities { [PSCustomObject]@{ SHAREPOINTENTERPRISE = $true } }
        Mock Invoke-CIPPBaselineOneDriveLicensedQuota {}
        Mock Get-CIPPBaselineOneDriveLicensedQuotaState { throw 'boom' }
    }

    It 'records an Error with the message and never runs the executor (<Mode>, <TriggeredBy>)' -ForEach @(
        @{ Mode = 'run'; TriggeredBy = 'schedule' }
        @{ Mode = 'oneoff'; TriggeredBy = 'manual' }
        @{ Mode = 'compare'; TriggeredBy = 'verification' }
    ) {
        $Result = Invoke-CIPPBaselineStandard -Item (New-EngineItem) -Mode $Mode -TriggeredBy $TriggeredBy

        $Result.Outcome | Should -Be 'Error'
        $Result.Status | Should -Be 'Error'
        $Result.Remediated | Should -BeFalse
        Should -Invoke Invoke-CIPPBaselineOneDriveLicensedQuota -Times 0 -Exactly
        Should -Invoke Set-CIPPBaselineResult -Times 1 -Exactly -ParameterFilter { $Detail -eq 'Error: boom' }
    }

    It 'does not keep a Compliant row green' {
        Mock Get-CIPPAzDataTableEntity { [PSCustomObject]@{ RowKey = 'OneDriveLicensedQuota'; Status = 'Compliant'; LastRun = 1 } }

        (Invoke-CIPPBaselineStandard -Item (New-EngineItem) -Mode 'run').Status | Should -Be 'Error'
    }

    It 'records a failed verification without clearing the pending verification flag' {
        Mock Get-CIPPAzDataTableEntity { [PSCustomObject]@{ RowKey = 'OneDriveLicensedQuota'; Status = 'Compliant'; PendingVerification = $true; LastRun = 1 } }

        $Result = Invoke-CIPPBaselineStandard -Item (New-EngineItem) -Mode 'compare' -TriggeredBy 'verification'

        $Result.Status | Should -Be 'Error'
        $Result.PendingVerification | Should -BeTrue
        Should -Invoke Set-CIPPBaselineResult -Times 1 -Exactly -ParameterFilter { $Result.PendingVerification -and $Detail -eq 'Error: boom' }
    }

    It 'does not re-collect, as a hook that throws never did' {
        Invoke-CIPPBaselineStandard -Item (New-EngineItem) -Mode 'run' | Out-Null

        Should -Invoke Set-CIPPDBCacheOneDriveQuotas -Times 0 -Exactly
        Should -Invoke Get-CIPPBaselineOneDriveLicensedQuotaState -Times 1 -Exactly
    }

    It 'records a prepare failure after cache collection instead of remediating from the initial empty read' {
        $script:CacheCollected = $false
        Mock Set-CIPPDBCacheOneDriveQuotas { $script:CacheCollected = $true }
        Mock Get-CIPPBaselineOneDriveLicensedQuotaState {
            if ($script:CacheCollected) { throw 'fresh cache could not be read' }
            @{ Current = $null }
        }

        $Result = Invoke-CIPPBaselineStandard -Item (New-EngineItem) -Mode 'run'

        $Result.Outcome | Should -Be 'Error'
        Should -Invoke Get-CIPPBaselineOneDriveLicensedQuotaState -Times 2 -Exactly
        Should -Invoke Set-CIPPBaselineResult -Times 1 -Exactly -ParameterFilter { $Detail -eq 'Error: fresh cache could not be read' }
        Should -Invoke Invoke-CIPPBaselineOneDriveLicensedQuota -Times 0 -Exactly
    }

    It 'grades as an error without writing a row when only grading, and still logs the failure once' {
        $Result = Invoke-CIPPBaselineStandard -Item (New-EngineItem) -Mode 'compare' -GradeOnly

        $Result.Status | Should -Be 'Error'
        Should -Invoke Set-CIPPBaselineResult -Times 0 -Exactly
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $Sev -eq 'Error' }
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $Sev -eq 'Error' -and $message -like 'OneDriveLicensedQuota: boom - Run *' }
    }

    It 'logs the failure exactly once on a normal run' {
        Invoke-CIPPBaselineStandard -Item (New-EngineItem) -Mode 'run' | Out-Null

        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $Sev -eq 'Error' }
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $Sev -eq 'Error' -and $message -like 'OneDriveLicensedQuota: boom*' }
    }
}

Describe 'Engine callers: a prepare hook that throws' {
    BeforeAll {
        function Set-CippUserAgentContext { param($Source, $TemplateId) }
        function Update-CippQueueEntry { param($RowKey, $Status, $Name) }
        . (Join-Path $script:RepoRoot 'Modules/CIPPActivityTriggers/Public/Entrypoints/Activity Triggers/Baselines/Push-CIPPBaselineStandard.ps1')
        . (Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public/Helpers/Get-CIPPBaselineStandardGrade.ps1')
    }
    BeforeEach {
        Mock Get-CIPPBaselineDefinition { $script:Definition }
        Mock Get-CIPPAzDataTableEntity { @() }
        Mock Set-CIPPBaselineResult {}
        Mock Write-LogMessage {}
        Mock Get-CIPPTenantCapabilities { [PSCustomObject]@{ SHAREPOINTENTERPRISE = $true } }
        Mock Invoke-CIPPBaselineOneDriveLicensedQuota {}
        Mock Get-CIPPBaselineOneDriveLicensedQuotaState { throw 'boom' }
    }

    It 'the baseline activity records the Error and returns no record to verify' {
        $Records = @(Push-CIPPBaselineStandard -Item @{ RunId = 'run-1'; Mode = 'run'; TriggeredBy = 'schedule'; Item = (New-EngineItem) })

        $Records.Count | Should -Be 0
        Should -Invoke Set-CIPPBaselineResult -Times 1 -Exactly -ParameterFilter { $Result.Status -eq 'Error' -and $Detail -eq 'Error: boom' }
        Should -Invoke Invoke-CIPPBaselineOneDriveLicensedQuota -Times 0 -Exactly
    }

    It 'a managed baseline grade reads No Data and writes nothing' {
        $Grade = Get-CIPPBaselineStandardGrade -TenantFilter 'contoso.onmicrosoft.com' -Standard 'OneDriveLicensedQuota'

        $Grade.Status | Should -Be 'No Data'
        Should -Invoke Get-CIPPBaselineOneDriveLicensedQuotaState -Times 1 -Exactly
        Should -Invoke Set-CIPPBaselineResult -Times 0 -Exactly
    }
}

Describe 'Engine callers: the Security Simulation grade of a standard that cannot be graded' {
    BeforeAll {
        function Test-CIPPStandardLicense { param($StandardName, $TenantFilter, $RequiredCapabilities, $Preset, [switch]$SkipLog) $true }
        . (Join-Path $script:RepoRoot 'Modules/CIPPTests/Public/Helpers/Get-CippSecuritySimulationContext.ps1')
        $script:SimRoot = Join-Path ([IO.Path]::GetTempPath()) ('secsim-' + [guid]::NewGuid().ToString('N'))
        $ScenarioDir = Join-Path $script:SimRoot 'Modules/CIPPTests/Public/Tests/SecuritySimulations'
        $null = New-Item -ItemType Directory -Path $ScenarioDir -Force
        Set-Content -Path (Join-Path $ScenarioDir 'scenarios.json') -Value '[{"id":"S1","steps":[{"id":"a","standards":[{"name":"OneDriveLicensedQuota"}]}]}]'
        $script:OldRoot = $env:CIPPRootPath
        $env:CIPPRootPath = $script:SimRoot
    }
    AfterAll {
        $env:CIPPRootPath = $script:OldRoot
        Remove-Item -Path $script:SimRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
    BeforeEach {
        $script:CippSecuritySimulationContext = $null
        Mock Get-CIPPBaselineDefinition { $script:Definition }
        Mock Get-CIPPAzDataTableEntity { @() }
        Mock Set-CIPPBaselineResult {}
        Mock Write-LogMessage {}
        Mock Get-CIPPTenantCapabilities { [PSCustomObject]@{ SHAREPOINTENTERPRISE = $true } }
        Mock Invoke-CIPPBaselineOneDriveLicensedQuota {}
    }

    It 'reads Could not evaluate, neither secure nor insecure, when the hook <Case>' -ForEach @(
        @{ Case = 'throws'; Hook = { throw 'boom' } }
        @{ Case = 'gives a reason'; Hook = { @{ Current = $null; NoDataReason = 'the read failed' } } }
    ) {
        Mock Get-CIPPBaselineOneDriveLicensedQuotaState $Hook

        $State = @((Get-CippSecuritySimulationContext -Tenant 'contoso.onmicrosoft.com').Standards.Values)[0]

        $State.status | Should -Be 'Could not evaluate'
        $State.compliant | Should -BeNullOrEmpty
        Should -Invoke Get-CIPPBaselineOneDriveLicensedQuotaState -Times 1
        Should -Invoke Set-CIPPBaselineResult -Times 0 -Exactly
    }
}

Describe 'Engine: a hook that cannot grade keeps an operator decision' {
    BeforeEach {
        Mock Get-CIPPBaselineDefinition { $script:Definition }
        Mock Set-CIPPBaselineResult {}
        Mock Add-CIPPBaselineHistoryEvent {}
        Mock Send-CIPPBaselineAlert {}
        Mock Write-LogMessage {}
        Mock Set-CIPPDBCacheOneDriveQuotas {}
        Mock Get-CIPPTenantCapabilities { [PSCustomObject]@{ SHAREPOINTENTERPRISE = $true } }
        Mock Invoke-CIPPBaselineOneDriveLicensedQuota {}
    }

    It 'keeps the <Status> verdict and records the error when the hook <Case>' -ForEach @(
        @{ Status = 'Accepted'; Case = 'gives a reason'; Hook = { @{ Current = $null; NoDataReason = 'the read failed' } } }
        @{ Status = 'Partially Accepted'; Case = 'gives a reason'; Hook = { @{ Current = $null; NoDataReason = 'the read failed' } } }
        @{ Status = 'Accepted'; Case = 'throws'; Hook = { throw 'boom' } }
        @{ Status = 'Denied - Remediate Pending'; Case = 'gives a reason'; Hook = { @{ Current = $null; NoDataReason = 'the read failed' } } }
        @{ Status = 'Drift'; Case = 'gives a reason'; Hook = { @{ Current = $null; NoDataReason = 'the read failed' } } }
        @{ Status = 'Drift'; Case = 'throws'; Hook = { throw 'boom' } }
    ) {
        $PriorStatus = $Status
        Mock Get-CIPPAzDataTableEntity { [PSCustomObject]@{ RowKey = 'OneDriveLicensedQuota'; Status = $PriorStatus; LastRun = 1; DeviationReason = 'agreed with the client' } }
        Mock Get-CIPPBaselineOneDriveLicensedQuotaState $Hook

        $Result = Invoke-CIPPBaselineStandard -Item (New-EngineItem) -Mode 'run'

        $Result.Outcome | Should -Be 'Error'
        $Result.Status | Should -Be $Status
        Should -Invoke Invoke-CIPPBaselineOneDriveLicensedQuota -Times 0 -Exactly
        Should -Invoke Set-CIPPBaselineResult -Times 1 -Exactly -ParameterFilter { $Result.Status -eq $Status -and $Result.Outcome -eq 'Error' -and $Detail -like 'Error: *' }
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $Sev -eq 'Error' }
        Should -Invoke Send-CIPPBaselineAlert -Times 0 -Exactly
    }

    It 'keeps an acceptance that has expired, so the next good run can act on its expiry' {
        $Past = [DateTimeOffset]::UtcNow.AddDays(-1).ToUnixTimeSeconds()
        Mock Get-CIPPAzDataTableEntity { [PSCustomObject]@{ RowKey = 'OneDriveLicensedQuota'; Status = 'Accepted'; LastRun = 1; DeviationReason = 'agreed with the client'; DeviationExpires = $Past } }
        Mock Get-CIPPBaselineOneDriveLicensedQuotaState { throw 'boom' }

        (Invoke-CIPPBaselineStandard -Item (New-EngineItem) -Mode 'run').Status | Should -Be 'Accepted'
        Should -Invoke Set-CIPPBaselineResult -Times 1 -Exactly -ParameterFilter { $Result.Status -eq 'Accepted' -and $Detail -eq 'Error: boom' }
    }

    It 'keeps an acceptance that has not expired yet' {
        $Future = [DateTimeOffset]::UtcNow.AddDays(1).ToUnixTimeSeconds()
        Mock Get-CIPPAzDataTableEntity { [PSCustomObject]@{ RowKey = 'OneDriveLicensedQuota'; Status = 'Accepted'; LastRun = 1; DeviationReason = 'agreed with the client'; DeviationExpires = $Future } }
        Mock Get-CIPPBaselineOneDriveLicensedQuotaState { throw 'boom' }

        (Invoke-CIPPBaselineStandard -Item (New-EngineItem) -Mode 'run').Status | Should -Be 'Accepted'
    }

    It 'turns a <Label> row into Error when the hook <Case>' -ForEach @(
        @{ Label = 'Compliant'; Status = 'Compliant'; Case = 'gives a reason'; Hook = { @{ Current = $null; NoDataReason = 'the read failed' } } }
        @{ Label = 'Compliant'; Status = 'Compliant'; Case = 'throws'; Hook = { throw 'boom' } }
        @{ Label = 'new'; Status = $null; Case = 'gives a reason'; Hook = { @{ Current = $null; NoDataReason = 'the read failed' } } }
    ) {
        $PriorStatus = $Status
        Mock Get-CIPPAzDataTableEntity { if ($PriorStatus) { [PSCustomObject]@{ RowKey = 'OneDriveLicensedQuota'; Status = $PriorStatus; LastRun = 1 } } }
        Mock Get-CIPPBaselineOneDriveLicensedQuotaState $Hook

        (Invoke-CIPPBaselineStandard -Item (New-EngineItem) -Mode 'run').Status | Should -Be 'Error'
        Should -Invoke Set-CIPPBaselineResult -Times 1 -Exactly -ParameterFilter { $Result.Status -eq 'Error' -and $Detail -like 'Error: *' }
    }
}

Describe 'Engine: the row a kept verdict is written to' {
    BeforeAll {
        . (Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public/Helpers/Set-CIPPBaselineResult.ps1')
        function Add-CIPPAzDataTableEntity { param($Entity, [switch]$Force) }
        $script:Diff = '[{"Property":"offenders.0","ExpectedValue":"","ReceivedValue":"adele@contoso.com"}]'
    }
    BeforeEach {
        $script:Written = $null
        Mock Get-CIPPBaselineDefinition { $script:Definition }
        Mock Add-CIPPAzDataTableEntity { $script:Written = $Entity }
        Mock Add-CIPPBaselineHistoryEvent {}
        Mock Remove-CIPPAzDataTableEntity {}
        Mock Send-CIPPBaselineAlert {}
        Mock Write-LogMessage {}
        Mock Get-CIPPTenantCapabilities { [PSCustomObject]@{ SHAREPOINTENTERPRISE = $true } }
        Mock Invoke-CIPPBaselineOneDriveLicensedQuota {}
        Mock Get-CIPPBaselineOneDriveLicensedQuotaState { throw 'boom' }
    }

    It 'rewrites a kept Drift row with its own diff, expected and current value, for the current stage and run' {
        Mock Get-CIPPAzDataTableEntity { [PSCustomObject]@{ RowKey = 'OneDriveLicensedQuota'; StandardName = 'OneDriveLicensedQuota'; Status = 'Drift'; Stage = 1; LastRun = 1; ExpectedValue = '{"offenders":[]}'; CurrentValue = '{"offenders":["adele@contoso.com"]}'; Diff = $script:Diff } }
        $Item = New-EngineItem
        $Item.Stage = 2; $Item.StageName = 'Second'

        $null = Invoke-CIPPBaselineStandard -Item $Item -Mode 'run' -RunId 'run-2'

        $script:Written.Status | Should -Be 'Drift'
        $script:Written.Diff | Should -Be $script:Diff
        $script:Written.ExpectedValue | Should -Be '{"offenders":[]}'
        $script:Written.CurrentValue | Should -Be '{"offenders":["adele@contoso.com"]}'
        $script:Written.Stage | Should -Be 2
        $script:Written.StageName | Should -Be 'Second'
        $script:Written.LastRun | Should -BeGreaterThan 1
        Should -Invoke Add-CIPPBaselineHistoryEvent -Times 1 -Exactly -ParameterFilter { $Outcome -eq 'Error' -and $Detail -eq 'Error: boom' -and $RunId -eq 'run-2' }
    }

    It 'moves a kept acceptance from a legacy row key to the current one with its reason, expiry and diff' {
        $Future = [DateTimeOffset]::UtcNow.AddDays(30).ToUnixTimeSeconds()
        Mock Get-CIPPAzDataTableEntity { [PSCustomObject]@{ RowKey = 'OneDriveLicensedQuota-template'; StandardName = 'OneDriveLicensedQuota'; Status = 'Accepted'; LastRun = 1; DeviationReason = 'agreed with the client'; DeviationBy = 'tech'; DeviationExpires = $Future; ExpectedValue = '{"offenders":[]}'; Diff = $script:Diff } }

        $null = Invoke-CIPPBaselineStandard -Item (New-EngineItem) -Mode 'run'

        Should -Invoke Remove-CIPPAzDataTableEntity -Times 1 -Exactly
        $script:Written.RowKey | Should -Be 'OneDriveLicensedQuota'
        $script:Written.Status | Should -Be 'Accepted'
        $script:Written.DeviationReason | Should -Be 'agreed with the client'
        $script:Written.DeviationExpires | Should -Be $Future
        $script:Written.Diff | Should -Be $script:Diff
    }

    It 'carries a one-item expected array and a diff holding an offset date through byte for byte' {
        $StoredExpected = '[{"displayName":"Policy A"}]'
        $StoredDiff = '[{"Property":"modified","ExpectedValue":"","ReceivedValue":"2026-03-04T05:06:07+02:00"}]'
        Mock Get-CIPPAzDataTableEntity { [PSCustomObject]@{ RowKey = 'OneDriveLicensedQuota'; Status = 'Drift'; LastRun = 1; ExpectedValue = $StoredExpected; Diff = $StoredDiff } }

        $null = Invoke-CIPPBaselineStandard -Item (New-EngineItem) -Mode 'run'

        $script:Written.ExpectedValue | Should -BeExactly $StoredExpected
        $script:Written.Diff | Should -BeExactly $StoredDiff
    }

    It 'keeps an unreadable stored diff exactly as stored' {
        Mock Get-CIPPAzDataTableEntity { [PSCustomObject]@{ RowKey = 'OneDriveLicensedQuota'; Status = 'Drift'; LastRun = 1; ExpectedValue = '{"offenders":[]}'; Diff = 'not json' } }

        $null = Invoke-CIPPBaselineStandard -Item (New-EngineItem) -Mode 'run'

        $script:Written.Diff | Should -BeExactly 'not json'
    }

    It 'acts on an acceptance that expired with remediate-on-expiry when the next good run follows a failed read' {
        $Past = [DateTimeOffset]::UtcNow.AddDays(-1).ToUnixTimeSeconds()
        $script:Store = [PSCustomObject]@{ PartitionKey = 'contoso.onmicrosoft.com'; RowKey = 'OneDriveLicensedQuota'; StandardName = 'OneDriveLicensedQuota'; Status = 'Accepted'; LastRun = 1; DeviationReason = 'agreed with the client'; DeviationExpires = $Past; RemediateOnExpire = $true; ExpectedValue = '{"offenders":[]}'; Diff = $script:Diff }
        Mock Get-CIPPAzDataTableEntity { $script:Store }
        Mock Add-CIPPAzDataTableEntity { $script:Store = [PSCustomObject]$Entity }
        $Item = New-EngineItem
        $Item.RemediateEnabled = $false

        $null = Invoke-CIPPBaselineStandard -Item $Item -Mode 'run'
        $script:Store.Status | Should -Be 'Accepted'
        $script:Store.RemediateOnExpire | Should -BeTrue
        Mock Get-CIPPBaselineOneDriveLicensedQuotaState { @{ Current = [PSCustomObject]@{ offenders = @('adele@contoso.com'); targets = @([PSCustomObject]@{ id = 'u1' }) } } }
        $null = Invoke-CIPPBaselineStandard -Item $Item -Mode 'run'

        Should -Invoke Invoke-CIPPBaselineOneDriveLicensedQuota -Times 1 -Exactly
    }
}

Describe 'Engine: a drifted row whose read fails and then recovers' {
    BeforeEach {
        $script:Row = [PSCustomObject]@{ RowKey = 'OneDriveLicensedQuota'; Status = 'Drift'; LastRun = 1 }
        Mock Get-CIPPBaselineDefinition { $script:Definition }
        Mock Get-CIPPAzDataTableEntity { $script:Row }
        Mock Set-CIPPBaselineResult { $script:Row.Status = $Result.Status }
        Mock Add-CIPPBaselineHistoryEvent {}
        Mock Send-CIPPBaselineAlert {}
        Mock Write-LogMessage {}
        Mock Set-CIPPDBCacheOneDriveQuotas {}
        Mock Get-CIPPTenantCapabilities { [PSCustomObject]@{ SHAREPOINTENTERPRISE = $true } }
        Mock Invoke-CIPPBaselineOneDriveLicensedQuota {}
        $script:AlertItem = @{ TenantFilter = 'contoso.onmicrosoft.com'; Standard = 'OneDriveLicensedQuota'; BaseName = 'OneDriveLicensedQuota'; Variables = [PSCustomObject]@{}; Tiers = @(); AlertEnabled = $true; RemediateEnabled = $false }
    }

    It 'sends no second drift alert when the next good run still drifts' {
        Mock Get-CIPPBaselineOneDriveLicensedQuotaState { throw 'boom' }
        $null = Invoke-CIPPBaselineStandard -Item $script:AlertItem -Mode 'run'
        Mock Get-CIPPBaselineOneDriveLicensedQuotaState { @{ Current = [PSCustomObject]@{ offenders = @('adele@contoso.com'); targets = @() } } }

        $Result = Invoke-CIPPBaselineStandard -Item $script:AlertItem -Mode 'run'

        $Result.Status | Should -Be 'Drift'
        $Result.AlertEvent | Should -BeNullOrEmpty
        Should -Invoke Send-CIPPBaselineAlert -Times 0 -Exactly
    }

    It 'grades Compliant as today when the next good run no longer drifts' {
        Mock Get-CIPPBaselineOneDriveLicensedQuotaState { @{ Current = $null; NoDataReason = 'the read failed' } }
        $null = Invoke-CIPPBaselineStandard -Item $script:AlertItem -Mode 'run'
        Mock Get-CIPPBaselineOneDriveLicensedQuotaState { @{ Current = [PSCustomObject]@{ offenders = @(); targets = @() } } }

        $Result = Invoke-CIPPBaselineStandard -Item $script:AlertItem -Mode 'run'

        $Result.Status | Should -Be 'Compliant'
        $script:Row.Status | Should -Be 'Compliant'
        Should -Invoke Send-CIPPBaselineAlert -Times 0 -Exactly
    }
}

Describe 'Engine: capabilities the prepared item needs' {
    BeforeEach {
        Mock Get-CIPPBaselineDefinition { $script:Definition }
        Mock Get-CIPPAzDataTableEntity { @() }
        Mock Set-CIPPBaselineResult {}
        Mock Add-CIPPBaselineHistoryEvent {}
        Mock Send-CIPPBaselineAlert {}
        Mock Write-LogMessage {}
        Mock Invoke-CIPPBaselineOneDriveLicensedQuota {}
        Mock Get-CIPPBaselineOneDriveLicensedQuotaState { @{ Current = [PSCustomObject]@{ offenders = @(); targets = @() }; RequiredCapabilities = @('AAD_PREMIUM_P2') } }
    }

    It 'skips as unlicensed without grading or remediating when the tenant lacks them' {
        Mock Get-CIPPTenantCapabilities { [PSCustomObject]@{ SHAREPOINTENTERPRISE = $true; AAD_PREMIUM = $true } }

        $Result = Invoke-CIPPBaselineStandard -Item (New-EngineItem) -Mode 'run' -Force

        $Result.Status | Should -Be 'Skipped - No License'
        $Result.LicenseAvailable | Should -BeFalse
        Should -Invoke Invoke-CIPPBaselineOneDriveLicensedQuota -Times 0 -Exactly
        Should -Invoke Set-CIPPBaselineResult -Times 1 -Exactly -ParameterFilter { $Result.Status -eq 'Skipped - No License' }
    }

    It 'grades normally when the tenant has them' {
        Mock Get-CIPPTenantCapabilities { [PSCustomObject]@{ SHAREPOINTENTERPRISE = $true; AAD_PREMIUM_P2 = $true } }

        (Invoke-CIPPBaselineStandard -Item (New-EngineItem) -Mode 'compare').Status | Should -Be 'Compliant'
    }

    It 'reads a flat list as any-of' {
        Mock Get-CIPPBaselineOneDriveLicensedQuotaState { @{ Current = [PSCustomObject]@{ offenders = @(); targets = @() }; RequiredCapabilities = @('AAD_PREMIUM_P2', 'Entra_Premium_Internet_Access') } }
        Mock Get-CIPPTenantCapabilities { [PSCustomObject]@{ SHAREPOINTENTERPRISE = $true; Entra_Premium_Internet_Access = $true } }

        (Invoke-CIPPBaselineStandard -Item (New-EngineItem) -Mode 'compare').Status | Should -Be 'Compliant'
    }

    It 'requires every nested group, as the definition-level check does' {
        Mock Get-CIPPBaselineOneDriveLicensedQuotaState { @{ Current = [PSCustomObject]@{ offenders = @(); targets = @() }; RequiredCapabilities = @(@('AAD_PREMIUM_P2'), @('Entra_Premium_Internet_Access')) } }
        Mock Get-CIPPTenantCapabilities { [PSCustomObject]@{ SHAREPOINTENTERPRISE = $true; AAD_PREMIUM_P2 = $true } }
        (Invoke-CIPPBaselineStandard -Item (New-EngineItem) -Mode 'compare').Status | Should -Be 'Skipped - No License'

        Mock Get-CIPPTenantCapabilities { [PSCustomObject]@{ SHAREPOINTENTERPRISE = $true; AAD_PREMIUM_P2 = $true; Entra_Premium_Internet_Access = $true } }
        (Invoke-CIPPBaselineStandard -Item (New-EngineItem) -Mode 'compare').Status | Should -Be 'Compliant'
    }

    It 'reads a group list the prepare hook built as a List' {
        Mock Get-CIPPBaselineOneDriveLicensedQuotaState {
            $Groups = [System.Collections.Generic.List[object]]::new()
            $Groups.Add(@('Entra_Premium_Internet_Access'))
            @{ Current = [PSCustomObject]@{ offenders = @(); targets = @() }; RequiredCapabilities = $Groups }
        }
        Mock Get-CIPPTenantCapabilities { [PSCustomObject]@{ SHAREPOINTENTERPRISE = $true; AAD_PREMIUM_P2 = $true } }
        (Invoke-CIPPBaselineStandard -Item (New-EngineItem) -Mode 'compare').Status | Should -Be 'Skipped - No License'
    }
}
Describe 'Engine: compare-only mode persists nothing' {
    BeforeEach {
        Mock Get-CIPPBaselineDefinition { $script:Definition }
        Mock Get-CIPPAzDataTableEntity { @() }
        Mock Set-CIPPBaselineResult {}
        Mock Add-CIPPBaselineHistoryEvent {}
        Mock Send-CIPPBaselineAlert {}
        Mock Write-LogMessage {}
        Mock Invoke-CIPPBaselineOneDriveLicensedQuota {}
        Mock Get-CIPPBaselineOneDriveLicensedQuotaState { @{ Current = [PSCustomObject]@{ offenders = @(); targets = @() } } }
    }

    It 'reports a tenant without the licence without writing a row' {
        Mock Get-CIPPTenantCapabilities { [PSCustomObject]@{ EXCHANGE_S_STANDARD = $true } }

        $Result = Invoke-CIPPBaselineStandard -Item (New-EngineItem) -Mode 'compare' -GradeOnly

        $Result.Status | Should -Be 'Skipped - No License'
        Should -Invoke Set-CIPPBaselineResult -Times 0 -Exactly
    }

    It 'reports a licence the prepare hook found missing without writing a row' {
        Mock Get-CIPPTenantCapabilities { [PSCustomObject]@{ SHAREPOINTENTERPRISE = $true } }
        Mock Get-CIPPBaselineOneDriveLicensedQuotaState { @{ Current = [PSCustomObject]@{ offenders = @(); targets = @() }; RequiredCapabilities = @('AAD_PREMIUM_P2') } }

        $Result = Invoke-CIPPBaselineStandard -Item (New-EngineItem) -Mode 'compare' -GradeOnly

        $Result.Status | Should -Be 'Skipped - No License'
        Should -Invoke Set-CIPPBaselineResult -Times 0 -Exactly
    }

    It 'still writes the row on a normal compare' {
        Mock Get-CIPPTenantCapabilities { [PSCustomObject]@{ EXCHANGE_S_STANDARD = $true } }

        Invoke-CIPPBaselineStandard -Item (New-EngineItem) -Mode 'compare' | Out-Null

        Should -Invoke Set-CIPPBaselineResult -Times 1 -Exactly -ParameterFilter { $Result.Status -eq 'Skipped - No License' }
    }
}
