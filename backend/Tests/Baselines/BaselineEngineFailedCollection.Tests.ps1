# A cache whose collection failed, or that has never been collected, has not been read: the engine
# reports No Data and never runs the executor. A cache that was collected and is empty is the truth,
# so create-if-missing still runs on it.

BeforeAll {
    $script:RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    function Write-LogMessage { param($API, $tenant, $message, $Sev, $LogData) }
    function Get-CippTable { param($tablename) @{} }
    function Get-CIPPTable { param($tablename) @{} }
    function ConvertTo-CIPPODataFilterValue { param($Value, $Type) "$Value" }
    function Get-CIPPAzDataTableEntity { param($Filter) }
    function Add-CIPPAzDataTableEntity { param($Entity) }
    function Remove-CIPPAzDataTableEntity { param($Entity, [switch]$Force) }
    function Add-CIPPBaselineHistoryEvent { param($TenantFilter, $Standard, $Mode, $TriggeredBy, $Outcome, $Detail, $RunId, $Remediated) }
    function Set-CIPPBaselineResult { param($Result, $Prior, $RunId, $Detail) }
    function Send-CIPPBaselineAlert { param($Result) }
    function New-CIPPDbRequest { param($TenantFilter, $Type, $Fields) }
    function Get-CIPPDbItem { param($TenantFilter, $Type, [switch]$CountsOnly) }
    function Get-CIPPTextReplacement { param($TenantFilter, $Text, [switch]$EscapeForJson) $Text }
    function Get-CIPPTenantCapabilities { param($TenantFilter) }
    function Get-CIPPBaselineDefinition { param($Name) }
    function Get-CippException { param($Exception) }
    function Set-CIPPDBCacheSPOTenant { param($TenantFilter) }
    function Set-CIPPDBCacheActivityBasedTimeoutPolicy { param($TenantFilter) }
    function Set-CIPPDBCacheExoTransportRules { param($TenantFilter) }
    function Get-CIPPSPOTenant { param($TenantFilter) }
    function New-GraphPostRequest { param($scope, $tenantid, $Uri, $Type, $Body, $ContentType, $AddedHeaders, $AsApp, [switch]$UseCertificate) }
    function Invoke-CIPPBaselineActivityBasedTimeout { param($Remediate, $TenantFilter, $Current) }
    function Invoke-CIPPBaselineTransportRuleTemplate { param($Remediate, $TenantFilter, $Current) }
    function Resolve-CIPPTransportRuleTemplate { param($Template, $TenantFilter) $Template }
    function Set-CIPPDBCacheOneDriveQuotas { param($TenantFilter) }
    function Get-CIPPBaselineOneDriveLicensedQuotaState { param($Item, $TenantFilter) }
    function Invoke-CIPPBaselineOneDriveLicensedQuota { param($Remediate, $TenantFilter, $Current) }
    function Set-CIPPDBCacheIntunePolicies { param($TenantFilter) }
    function Repair-CIPPIntuneTemplateNesting { param($Template, $Table) $Template }
    function Sync-CIPPReusablePolicySettings { param($TemplateInfo, $Tenant) }
    function Set-CIPPIntunePolicy { param($TemplateType, $Description, $DisplayName, $RawJSON, $AssignTo, $ExcludeGroup, $TenantFilter, $AssignmentMode) }

    . (Join-Path $script:RepoRoot 'Modules/CIPPCore/Public/Get-CIPPIntuneCompareExclusions.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPCore/Public/Compare-CIPPIntuneObject.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPCore/Public/Set-CIPPSPOTenant.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPCore/Public/Get-CIPPIntuneTemplateType.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPCore/Public/Get-CIPPIntunePolicyName.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPCore/Public/Get-CIPPIntuneAssignTarget.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public/Helpers/Get-CIPPBaselineCommand.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public/Helpers/Expand-CIPPBaselineToken.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public/Helpers/Test-CIPPBaselineCacheCollected.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public/Helpers/Get-CIPPBaselineCacheRows.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public/Helpers/Wait-CIPPBaselineCacheReady.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public/Helpers/Invoke-CIPPBaselineStandard.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public/Executors/Invoke-CIPPBaselineSPOTenant.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public/Executors/Invoke-CIPPBaselineIntuneTemplate.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public/PrepareHooks/Get-CIPPBaselineActivityBasedTimeoutState.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public/PrepareHooks/Get-CIPPBaselineTransportRuleTemplateState.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public/PrepareHooks/Get-CIPPBaselineIntuneTemplateState.ps1')

    $script:Definitions = @{}
    foreach ($Name in 'SPDisableStoreAccess', 'ActivityBasedTimeout', 'TransportRuleTemplate', 'OneDriveLicensedQuota', 'IntuneTemplate') {
        $File = Get-ChildItem -Recurse -Filter "$Name.json" (Join-Path $script:RepoRoot 'Config/BaselineStandards') | Select-Object -First 1
        $script:Definitions[$Name] = Get-Content $File.FullName -Raw | ConvertFrom-Json
    }
    function New-EngineItem {
        param($Name = 'SPDisableStoreAccess', $Variables = [PSCustomObject]@{})
        @{ TenantFilter = 'contoso.onmicrosoft.com'; Standard = $Name; BaseName = $Name; Variables = $Variables; Tiers = @(); AlertEnabled = $true; AlertOnRemediate = $true; RemediateEnabled = $true }
    }
    function New-PriorRow {
        param($Status, $AcceptedPaths = '{}', $Expires = '', [bool]$RemediateOnExpire = $false)
        [PSCustomObject]@{
            PartitionKey = 'contoso.onmicrosoft.com'; RowKey = 'SPDisableStoreAccess'; StandardName = 'SPDisableStoreAccess'; Status = $Status; LastRun = 100
            AcceptedPaths = $AcceptedPaths; DeviationReason = 'ticket 42'; DeviationExpires = $Expires; RemediateOnExpire = $RemediateOnExpire
            Diff = '[{"Property":"DisableSharePointStoreAccess","ExpectedValue":true,"ReceivedValue":false}]'; ExpectedValue = '{"DisableSharePointStoreAccess":true}'
        }
    }
}

Describe 'Engine: a cache that could not be read' {
    BeforeEach {
        Mock Get-CIPPBaselineDefinition { $script:Definitions[$Name] }
        Mock Get-CIPPAzDataTableEntity { @() }
        Mock Set-CIPPBaselineResult {}
        Mock Add-CIPPBaselineHistoryEvent {}
        Mock Send-CIPPBaselineAlert {}
        Mock Write-LogMessage {}
        Mock Get-CIPPTenantCapabilities { [PSCustomObject]@{ SHAREPOINTENTERPRISE = $true; EXCHANGE_S_ENTERPRISE = $true } }
        Mock Get-CIPPDbItem {}
        Mock New-CIPPDbRequest {}
        Mock Set-CIPPDBCacheSPOTenant {}
        Mock Get-CIPPSPOTenant { [PSCustomObject]@{ TenantFilter = 'contoso.onmicrosoft.com'; _ObjectIdentity_ = 'tenant-identity'; SharepointPrefix = 'contoso'; SharepointDomain = 'sharepoint.com' } }
        Mock New-GraphPostRequest { @([PSCustomObject]@{ SchemaVersion = '15.0.0.0' }) }
    }

    It 'sends no SharePoint settings write when the collection <Case> (<Mode>)' -ForEach @(
        @{ Case = 'throws'; Mode = 'run' }
        @{ Case = 'throws'; Mode = 'oneoff' }
        @{ Case = 'leaves the cache uncollected'; Mode = 'run' }
        @{ Case = 'leaves the cache uncollected'; Mode = 'oneoff' }
    ) {
        if ($Case -eq 'throws') { Mock Set-CIPPDBCacheSPOTenant { throw 'The SharePoint admin endpoint returned no tenant configuration' } }

        $Result = Invoke-CIPPBaselineStandard -Item (New-EngineItem) -Mode $Mode -Force

        Should -Invoke New-GraphPostRequest -Times 0 -Exactly
        $Result.Outcome | Should -Be 'Skipped-NoCache'
        $Result.Status | Should -Be 'No Data'
        $Result.Remediated | Should -BeFalse
    }

    It 'still writes the setting when the collected cache shows drift, without reading the collection marker' {
        Mock New-CIPPDbRequest { [PSCustomObject]@{ DisableSharePointStoreAccess = $false } }

        $Result = Invoke-CIPPBaselineStandard -Item (New-EngineItem) -Mode 'run'

        Should -Invoke New-GraphPostRequest -Times 1 -Exactly
        Should -Invoke Get-CIPPDbItem -Times 0 -Exactly
        $Result.Outcome | Should -Be 'Remediated'
    }

    It 'tells the technician why Remediate Now changed nothing: <Case>' -ForEach @(
        @{ Case = 'the collection failed'; Reason = 'collecting the SPOTenant cache failed: The SharePoint admin endpoint returned no tenant configuration' }
        @{ Case = 'the cache was never collected'; Reason = 'the SPOTenant cache has no data for this tenant after collection - check the CIPPDBCache log entries for this tenant for the collection error' }
    ) {
        if ($Case -eq 'the collection failed') { Mock Set-CIPPDBCacheSPOTenant { throw 'The SharePoint admin endpoint returned no tenant configuration' } }

        $null = Invoke-CIPPBaselineStandard -Item (New-EngineItem) -Mode 'oneoff' -TriggeredBy 'tech@contoso.com' -Force

        Should -Invoke Set-CIPPBaselineResult -Times 1 -Exactly -ParameterFilter { $Detail -eq "No Data: $Reason" -and $Result.Status -eq 'No Data' }
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $message -like "SPDisableStoreAccess: $Reason - reported as No Data, remediation does not apply.*" }
        Should -Invoke Write-LogMessage -Times 0 -Exactly -ParameterFilter { $message -like 'Successfully changed*' }
    }

    It 'keeps <Label> row exactly as it was when the collection fails' -ForEach @(
        @{ Label = 'an Accepted'; Status = 'Accepted'; Paths = '{}'; Expires = ''; OnExpire = $false }
        @{ Label = 'an expired Accepted (remediate on expiry)'; Status = 'Accepted'; Paths = '{}'; Expires = '1000'; OnExpire = $true }
        @{ Label = 'a Partially Accepted'; Status = 'Partially Accepted'; Paths = '{"DisableSharePointStoreAccess":{"verdict":"accept"}}'; Expires = ''; OnExpire = $false }
        @{ Label = 'a Denied - Remediate Pending'; Status = 'Denied - Remediate Pending'; Paths = '{}'; Expires = ''; OnExpire = $false }
        @{ Label = 'a Drift'; Status = 'Drift'; Paths = '{}'; Expires = ''; OnExpire = $false }
    ) {
        $Prior = New-PriorRow -Status $Status -AcceptedPaths $Paths -Expires $Expires -RemediateOnExpire $OnExpire
        Mock Get-CIPPAzDataTableEntity { $Prior }
        Mock Set-CIPPDBCacheSPOTenant { throw 'collection refused' }

        $Result = Invoke-CIPPBaselineStandard -Item (New-EngineItem) -Mode 'run'

        Should -Invoke New-GraphPostRequest -Times 0 -Exactly
        Should -Invoke Set-CIPPBaselineResult -Times 0 -Exactly
        Should -Invoke Add-CIPPBaselineHistoryEvent -Times 0 -Exactly
        $Result.Status | Should -Be $Status
    }

    It 'still creates the policy when its cache was collected and holds none' {
        Mock Get-CIPPDbItem { [PSCustomObject]@{ RowKey = 'ActivityBasedTimeoutPolicy-Count'; DataCount = 0 } }
        Mock Invoke-CIPPBaselineActivityBasedTimeout {}

        $Result = Invoke-CIPPBaselineStandard -Item (New-EngineItem -Name 'ActivityBasedTimeout' -Variables ([PSCustomObject]@{ timeout = '01:00:00' })) -Mode 'run'

        Should -Invoke Invoke-CIPPBaselineActivityBasedTimeout -Times 1 -Exactly
        $Result.Outcome | Should -Be 'Remediated'
    }

    It 'still creates the transport rule when the rule cache was collected and is empty' {
        Mock Get-CIPPDbItem { [PSCustomObject]@{ RowKey = 'ExoTransportRules-Count'; DataCount = 0 } }
        Mock Get-CIPPAzDataTableEntity { [PSCustomObject]@{ JSON = '{"name":"Block executables"}' } } -ParameterFilter { $Filter -like "*TransportTemplate*" }
        Mock Invoke-CIPPBaselineTransportRuleTemplate {}

        $Result = Invoke-CIPPBaselineStandard -Item (New-EngineItem -Name 'TransportRuleTemplate' -Variables ([PSCustomObject]@{ transportRuleTemplate = 'tpl-1' })) -Mode 'run'

        Should -Invoke Invoke-CIPPBaselineTransportRuleTemplate -Times 1 -Exactly
        $Result.Outcome | Should -Be 'Remediated'
    }

    It 'creates without another read when the required-cache check already found the cache collected' {
        Mock Wait-CIPPBaselineCacheReady { $false }
        Mock Get-CIPPBaselineOneDriveLicensedQuotaState { @{ Current = $null } }
        Mock Invoke-CIPPBaselineOneDriveLicensedQuota {}

        $Result = Invoke-CIPPBaselineStandard -Item (New-EngineItem -Name 'OneDriveLicensedQuota') -Mode 'run'

        Should -Invoke Invoke-CIPPBaselineOneDriveLicensedQuota -Times 1 -Exactly
        Should -Invoke Get-CIPPDbItem -Times 0 -Exactly
        $Result.Outcome | Should -Be 'Remediated'
    }

    Context 'Intune settings catalog template after a partial refresh' {
        BeforeEach {
            $script:IntuneCatalogCollected = $false
            Mock Get-CIPPTenantCapabilities { [PSCustomObject]@{ MICROSOFTINTUNEPLAN1 = $true } }
            Mock Get-CIPPAzDataTableEntity {
                [PSCustomObject]@{ RowKey = 'tpl-1'; JSON = '{"Type":"Catalog","Displayname":"Example","RAWJson":"{\"name\":\"Example\",\"settings\":[]}"}' }
            } -ParameterFilter { $Filter -eq "PartitionKey eq 'IntuneTemplate'" }
            Mock Get-CIPPDbItem {
                if ($Type -eq 'IntuneDeviceConfigurations' -or ($Type -eq 'IntuneConfigurationPolicies' -and $script:IntuneCatalogCollected)) {
                    [PSCustomObject]@{ RowKey = "$Type-Count"; DataCount = 0; Timestamp = Get-Date }
                }
            }
            Mock Set-CIPPDBCacheIntunePolicies {}
            Mock Set-CIPPIntunePolicy {}
            $script:IntuneItem = New-EngineItem -Name 'IntuneTemplate' -Variables ([PSCustomObject]@{ intuneTemplate = 'tpl-1'; assignTo = 'On' })
        }

        It 'skips the deploy when only the representative family was collected (<Mode>)' -ForEach @(
            @{ Mode = 'run' }
            @{ Mode = 'oneoff' }
        ) {
            $Result = Invoke-CIPPBaselineStandard -Item $script:IntuneItem -Mode $Mode -Force

            Should -Invoke Set-CIPPDBCacheIntunePolicies -Times 1 -Exactly
            Should -Invoke Set-CIPPIntunePolicy -Times 0 -Exactly
            Should -Invoke Set-CIPPBaselineResult -Times 1 -Exactly -ParameterFilter { $Detail -like 'No Data: the IntuneConfigurationPolicies cache *' }
            $Result.Outcome | Should -Be 'Skipped-NoCache'
        }

        It 'deploys when the template family refreshed successfully and is empty' {
            Mock Set-CIPPDBCacheIntunePolicies { $script:IntuneCatalogCollected = $true }

            $Result = Invoke-CIPPBaselineStandard -Item $script:IntuneItem -Mode 'run'

            Should -Invoke Set-CIPPIntunePolicy -Times 1 -Exactly
            $Result.Outcome | Should -Be 'Remediated'
        }
    }
}
