# Pester tests for the audit log feed timer: tenant scope (alert rules and Account Monitoring), cursor backoff, and the
# token check before a tenant is listed.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $Public = Join-Path $RepoRoot 'Modules/CIPPCore/Public'

    function Get-CippTable { param($TableName) @{ TableName = $TableName } }
    function Get-CIPPAzDataTableEntity { param($TableName, $Context, $Filter, $Property) }
    function Add-CIPPAzDataTableEntity { param($TableName, $Context, $Entity, [switch]$Force, $OperationType) }
    function Remove-CIPPAzDataTableEntity { param($TableName, $Context, $Entity, [switch]$Force) }
    function Expand-CIPPTenantGroups { param($TenantFilter) }
    function Get-Tenants { param([switch]$IncludeErrors) }
    function Start-CIPPOrchestrator { param($InputObject) }
    function Write-LogMessage { param($API, $tenant, $message, $sev, $LogData) }
    function Get-CippException { param($Exception) }
    function Get-CIPPTable { param($TableName) @{ TableName = $TableName } }
    function Get-CIPPAccountMonitorTenant {}
    Add-Type -Path (Join-Path $RepoRoot 'Shared/CIPPSharp/bin/CIPPSharp.dll') -ErrorAction SilentlyContinue

    function New-Rule([object[]]$Tenants, [object[]]$Excluded, [string]$Type) {
        [pscustomobject]@{
            PartitionKey = 'Webhookv2'; Disabled = $false; Type = $Type
            Tenants = ConvertTo-Json -InputObject @($Tenants) -Compress
            excludedTenants = if ($Excluded) { ConvertTo-Json -InputObject @($Excluded) -Compress }
        }
    }

    # The same stand-in for Craft's bridge as the scheduler tests, so either file can load it first.
    if (-not ('Craft.Services.OrchestratorBridge' -as [type])) {
        Add-Type -TypeDefinition @'
namespace Craft.Services {
    public static class OrchestratorBridge {
        public static System.Collections.Generic.List<object[]> Calls = new System.Collections.Generic.List<object[]>();
        public static System.Collections.Generic.HashSet<string> ActiveNames = new System.Collections.Generic.HashSet<string>();
        public static bool IsRunActive(string name) { return ActiveNames.Contains(name); }
        public static void QueueOrchestrationFromFile(string name, string batchFilePath, int priority,
            string postExecFunctionName, string postExecParametersJson, string reference, string parentRunName,
            bool sequential, bool allowCollision, int maxConcurrency, bool stopOnFailure) {
            Calls.Add(new object[] { name, parentRunName, allowCollision, priority, sequential, maxConcurrency, stopOnFailure });
            System.IO.File.Delete(batchFilePath);
        }
    }
}
'@
    }

    . (Join-Path $Public 'AuditLogs/Get-CIPPAuditLogTenantScope.ps1')
    . (Join-Path $Public 'Webhooks/Start-CIPPAuditLogFeedListRun.ps1')
    function Push-AuditLogFeedFanOutV3 { param($Item) }
    . (Join-Path $Public 'Webhooks/Get-CIPPAuditLogRuleAnchor.ps1')
    . (Join-Path $Public 'Webhooks/Split-CIPPAuditLogConditions.ps1')
    . (Join-Path $Public 'Webhooks/Resolve-CIPPAuditLogConditionVariable.ps1')
    . (Join-Path $Public 'Entrypoints/Orchestrator Functions/Start-AuditLogFeedV3.ps1')
}

Describe 'Get-CIPPAuditLogTenantScope' {
    BeforeEach {
        Mock Expand-CIPPTenantGroups { foreach ($T in $TenantFilter) { [pscustomobject]@{ value = $T.value } } }
        Mock Get-Tenants {
            [pscustomobject]@{ defaultDomainName = 'contoso.com'; customerId = 'tid-1' }
            [pscustomobject]@{ defaultDomainName = 'fabrikam.com'; customerId = 'tid-2' }
            [pscustomobject]@{ defaultDomainName = 'off.com'; customerId = 'tid-3' }
        }
        $script:Rules = @()
        $script:Disabled = @([pscustomobject]@{ RowKey = 'off.com'; ExpiresAtUnix = [datetimeoffset]::UtcNow.AddHours(1).ToUnixTimeSeconds() })
        $script:Covered = @()
        Mock Get-CIPPAccountMonitorTenant { $script:Covered }
        Mock Get-CIPPAzDataTableEntity { if ($TableName -eq 'WebhookRules') { $script:Rules } elseif ($TableName -eq 'AuditLogDisabledTenants') { $script:Disabled } }
    }

    It 'unions the content types of every rule covering a tenant' {
        $script:Rules = @((New-Rule -Tenants @(@{ value = 'contoso.com' }) -Type 'Audit.Exchange'), (New-Rule -Tenants @(@{ value = 'AllTenants' }) -Type 'Audit.AzureActiveDirectory'))
        $Scope = @(Get-CIPPAuditLogTenantScope)
        ($Scope.Where({ $_.defaultDomainName -eq 'contoso.com' }))[0].ContentTypes | Sort-Object | Should -Be @('Audit.AzureActiveDirectory', 'Audit.Exchange')
        ($Scope.Where({ $_.defaultDomainName -eq 'fabrikam.com' }))[0].ContentTypes | Should -Be @('Audit.AzureActiveDirectory')
    }

    It 'treats a rule without a type as Exchange and Azure AD' {
        $script:Rules = @(New-Rule -Tenants @(@{ value = 'contoso.com' }))
        (@(Get-CIPPAuditLogTenantScope)[0].ContentTypes | Sort-Object) | Should -Be @('Audit.AzureActiveDirectory', 'Audit.Exchange')
    }

    It 'reads SharePoint and General only for rules of that type' {
        $script:Rules = @((New-Rule -Tenants @(@{ value = 'contoso.com' }) -Type 'Audit.SharePoint'), (New-Rule -Tenants @(@{ value = 'fabrikam.com' }) -Type 'Audit.General'))
        $Scope = @(Get-CIPPAuditLogTenantScope)
        ($Scope.Where({ $_.defaultDomainName -eq 'contoso.com' }))[0].ContentTypes | Should -Be @('Audit.SharePoint')
        ($Scope.Where({ $_.defaultDomainName -eq 'fabrikam.com' }))[0].ContentTypes | Should -Be @('Audit.General')
    }

    It 'reads Azure AD and Exchange for a tenant Account Monitoring covers, with no alert rule at all' {
        $script:Covered = @([pscustomobject]@{ Source = 'Tenant'; Tenant = [pscustomobject]@{ customerId = 'tid-2' }; Settings = [pscustomobject]@{ CaseLevel = 'High' } })
        $Scope = @(Get-CIPPAuditLogTenantScope)
        $Scope | Should -HaveCount 1
        $Scope[0].defaultDomainName | Should -Be 'fabrikam.com'
        ($Scope[0].ContentTypes | Sort-Object) | Should -Be @('Audit.AzureActiveDirectory', 'Audit.Exchange')
        $Scope[0].Monitor.CaseLevel | Should -Be 'High'
    }

    It 'keeps the content types of the alert rules next to the ones Account Monitoring reads' {
        $script:Rules = @(New-Rule -Tenants @(@{ value = 'fabrikam.com' }) -Type 'Audit.SharePoint')
        $script:Covered = @([pscustomobject]@{ Source = 'Group'; Tenant = [pscustomobject]@{ customerId = 'tid-2' }; Settings = [pscustomobject]@{} })
        $Tenant = @(Get-CIPPAuditLogTenantScope)[0]
        ($Tenant.ContentTypes | Sort-Object) | Should -Be @('Audit.AzureActiveDirectory', 'Audit.Exchange', 'Audit.SharePoint')
    }

    It 'leaves out a tenant in conflict, and one whose settings are paused' {
        $script:Covered = @(
            [pscustomobject]@{ Source = 'Conflict'; Tenant = [pscustomobject]@{ customerId = 'tid-1' }; Settings = $null }
            [pscustomobject]@{ Source = 'Tenant'; Tenant = [pscustomobject]@{ customerId = 'tid-2' }; Settings = [pscustomobject]@{ Paused = $true } }
        )
        @(Get-CIPPAuditLogTenantScope) | Should -HaveCount 0
    }

    It 'leaves out excluded and auditing-disabled tenants' {
        $script:Rules = @(New-Rule -Tenants @(@{ value = 'AllTenants' }) -Excluded @(@{ value = 'fabrikam.com' }) -Type 'Audit.Exchange')
        @(Get-CIPPAuditLogTenantScope).defaultDomainName | Should -Be @('contoso.com')
    }
}

Describe 'Start-AuditLogFeedV3' {
    BeforeEach {
        $script:Started = [System.Collections.Generic.List[object]]::new()
        $script:CursorRows = @()
        $script:Scope = @([pscustomobject]@{ defaultDomainName = 'contoso.com'; customerId = 'tid-1'; ContentTypes = @('Audit.AzureActiveDirectory', 'Audit.Exchange'); Monitor = $null })
        Mock Get-CIPPAuditLogTenantScope { $script:Scope }
        Mock Get-CIPPAzDataTableEntity { if ($TableName -eq 'AuditLogFeedCursor') { $script:CursorRows } }
        Mock Add-CIPPAzDataTableEntity {}
        Mock Start-CIPPOrchestrator { $script:Started.Add($InputObject) }
        Mock Push-AuditLogFeedFanOutV3 {}
        Mock Write-LogMessage {}
        [Craft.Services.OrchestratorBridge]::ActiveNames.Clear()
    }

    It 'leaves a cycle that is still <Active> be' -ForEach @(@{ Active = 'AuditLogFeedListV3' }, @{ Active = 'AuditLogFeedBlobsV3' }) {
        [void][Craft.Services.OrchestratorBridge]::ActiveNames.Add($Active)
        Start-AuditLogFeedV3
        $script:Started | Should -HaveCount 0
    }

    It 'lists every feed on every tick, at top priority' {
        $script:Scope = @(
            [pscustomobject]@{ defaultDomainName = 'contoso.com'; customerId = 'tid-1'; ContentTypes = @('Audit.AzureActiveDirectory', 'Audit.Exchange', 'Audit.SharePoint'); Monitor = [pscustomobject]@{} }
            [pscustomobject]@{ defaultDomainName = 'fabrikam.com'; customerId = 'tid-2'; ContentTypes = @('Audit.Exchange'); Monitor = $null }
        )
        $script:CursorRows = @([pscustomobject]@{ PartitionKey = 'tid-1'; RowKey = 'Audit.Exchange'; LastPolledUtc = [datetime]::UtcNow.AddSeconds(-61) })
        Mock Get-CIPPAzDataTableEntity { if ($TableName -eq 'AuditLogFeedCursor') { $script:CursorRows } elseif ($TableName -eq 'AccountMonitorFeed') { [pscustomobject]@{ PartitionKey = 'tid-1'; RowKey = 'Learning'; Status = 'Learned' } } }
        Start-AuditLogFeedV3
        $script:Started | Should -HaveCount 1
        $Run = $script:Started[0]
        $Run.OrchestratorName | Should -Be 'AuditLogFeedListV3'
        $Run.Priority | Should -Be 0
        $Tenants = @($Run.Batch.Tenants)
        $Tenants.Where({ $_.TenantFilter -eq 'contoso.com' })[0].ContentTypes | Should -Be @('Audit.AzureActiveDirectory', 'Audit.Exchange', 'Audit.SharePoint')
    }

    It 'leaves out a content type in backoff and passes the other cursor along' {
        $script:CursorRows = @(
            [pscustomobject]@{ PartitionKey = 'tid-1'; RowKey = 'Audit.Exchange'; NextAttemptUtc = [datetime]::UtcNow.AddHours(1) }
            [pscustomobject]@{ PartitionKey = 'tid-1'; RowKey = 'Audit.AzureActiveDirectory'; ListFromUtc = [datetime]'2026-10-17T04:30:00Z'; LastEndUtc = [datetime]'2026-10-17T05:00:00Z'; ListedThroughUtc = [datetime]'2026-10-17T06:00:00Z'; Attempts = 2 }
        )
        Start-AuditLogFeedV3
        $Tenant = $script:Started[0].Batch[0].Tenants[0]
        $Tenant.ContentTypes | Should -Be @('Audit.AzureActiveDirectory')
        $Tenant.Cursors['Audit.AzureActiveDirectory'].ListedThroughUtc | Should -Be ([datetime]'2026-10-17T06:00:00Z')
        $Tenant.Cursors['Audit.AzureActiveDirectory'].ListFromUtc | Should -Be ([datetime]'2026-10-17T04:30:00Z')
    }

    It 'fans out the blobs left from an earlier cycle when no tenant is due' {
        $script:CursorRows = foreach ($Ct in 'Audit.Exchange', 'Audit.AzureActiveDirectory') { [pscustomobject]@{ PartitionKey = 'tid-1'; RowKey = $Ct; NextAttemptUtc = [datetime]::UtcNow.AddHours(1) } }
        Start-AuditLogFeedV3
        $script:Started | Should -HaveCount 0
        Should -Invoke Push-AuditLogFeedFanOutV3 -Times 1 -Exactly -ParameterFilter { $Item.Parameters.Run -eq 0 -and $Item.Parameters.CycleStartUtc }
    }

    It 'moves a tenant''s cursors from its old domain key to its customerId, keeping where it was read up to' {
        $script:CursorRows = @([pscustomobject]@{ PartitionKey = 'contoso.com'; RowKey = 'Audit.Exchange'; ETag = 'e'; ListFromUtc = [datetime]'2026-10-17T04:30:00Z'; ListedThroughUtc = [datetime]'2026-10-17T06:00:00Z'; Attempts = 1 })
        Mock Add-CIPPAzDataTableEntity {}
        Mock Remove-CIPPAzDataTableEntity {}
        Start-AuditLogFeedV3
        Should -Invoke Add-CIPPAzDataTableEntity -Times 1 -Exactly -ParameterFilter { $TableName -eq 'AuditLogFeedCursor' -and @($Entity).Count -eq 1 -and $Entity[0].PartitionKey -eq 'tid-1' -and $Entity[0].RowKey -eq 'Audit.Exchange' -and $Entity[0].ListedThroughUtc -eq [datetime]'2026-10-17T06:00:00Z' -and -not $Entity[0].ContainsKey('ETag') }
        Should -Invoke Remove-CIPPAzDataTableEntity -Times 1 -Exactly -ParameterFilter { $TableName -eq 'AuditLogFeedCursor' -and $Entity[0].PartitionKey -eq 'contoso.com' -and $Entity[0].RowKey -eq 'Audit.Exchange' }
        $Tenant = $script:Started[0].Batch[0].Tenants.Where({ $_.TenantFilter -eq 'contoso.com' })[0]
        $Tenant.Cursors['Audit.Exchange'].ListFromUtc | Should -Be ([datetime]'2026-10-17T04:30:00Z')
    }

    It 'leaves out a tenant whose token is known to have failed, and keeps listing the others' {
        $Key = [CIPP.CIPPTokenCache]::BuildKey('tid-1', 'https://manage.office.com/.default', $false, [string]$env:ApplicationID, 'refresh_token')
        [CIPP.CIPPTokenCache]::Store("$Key|failed", 'AADSTS700082: expired', [DateTimeOffset]::UtcNow.ToUnixTimeSeconds() + 600)
        try {
            $script:Scope = @(
                [pscustomobject]@{ defaultDomainName = 'contoso.com'; customerId = 'tid-1'; ContentTypes = @('Audit.Exchange'); Monitor = $null }
                [pscustomobject]@{ defaultDomainName = 'fabrikam.com'; customerId = 'tid-2'; ContentTypes = @('Audit.Exchange'); Monitor = $null }
            )
            Start-AuditLogFeedV3
            @($script:Started[0].Batch[0].Tenants).TenantFilter | Should -Be @('fabrikam.com')
        } finally { [CIPP.CIPPTokenCache]::Remove("$Key|failed") }
    }

    It 'reads the sign-in history of a monitored tenant once, before its sign-ins are judged, even while a cycle is going' {
        $script:Scope = @([pscustomobject]@{ defaultDomainName = 'contoso.com'; customerId = 'tid-1'; ContentTypes = @('Audit.Exchange'); Monitor = [pscustomobject]@{} })
        [void][Craft.Services.OrchestratorBridge]::ActiveNames.Add('AuditLogFeedBlobsV3')
        Start-AuditLogFeedV3
        $script:Started.Where({ $_.OrchestratorName -eq 'AccountMonitorLearn_tid-1' }) | Should -HaveCount 1
        Should -Invoke Add-CIPPAzDataTableEntity -Times 1 -Exactly -ParameterFilter { $Entity.RowKey -eq 'Learning' -and $Entity.Status -eq 'Learning' }
    }

    It 'starts learning for 25 tenants on the first tick and the rest on the following ticks, so enabling a large instance does not take every worker slot' {
        $script:Scope = @(foreach ($n in 1..120) { [pscustomobject]@{ defaultDomainName = "t$n.com"; customerId = "tid-$n"; ContentTypes = @('Audit.Exchange'); Monitor = [pscustomobject]@{} } })
        Start-AuditLogFeedV3
        $script:Started.Where({ $_.OrchestratorName -like 'AccountMonitorLearn*' }) | Should -HaveCount 25
    }

    It 'starts at most 75 a tick however long ago the last tenant started' {
        $script:Scope = @(foreach ($n in 1..120) { [pscustomobject]@{ defaultDomainName = "t$n.com"; customerId = "tid-$n"; ContentTypes = @('Audit.Exchange'); Monitor = [pscustomobject]@{} } })
        Mock Get-CIPPAzDataTableEntity { if ($TableName -eq 'AccountMonitorFeed') { [pscustomobject]@{ PartitionKey = 'earlier'; RowKey = 'Learning'; Status = 'Learned'; StartedAt = [datetime]::UtcNow.AddHours(-2).ToString('o') } } }
        Start-AuditLogFeedV3
        $script:Started.Where({ $_.OrchestratorName -like 'AccountMonitorLearn*' }) | Should -HaveCount 75
    }

    It 'starts 25 a minute from the last start, however long the feed''s cadence is' {
        $script:Scope = @(foreach ($n in 1..120) { [pscustomobject]@{ defaultDomainName = "t$n.com"; customerId = "tid-$n"; ContentTypes = @('Audit.Exchange'); Monitor = [pscustomobject]@{} } })
        Mock Get-CIPPAzDataTableEntity { if ($TableName -eq 'AccountMonitorFeed') { [pscustomobject]@{ PartitionKey = 'earlier'; RowKey = 'Learning'; Status = 'Learned'; StartedAt = [datetime]::UtcNow.AddMinutes(-1).ToString('o') } } }
        Start-AuditLogFeedV3
        $script:Started.Where({ $_.OrchestratorName -like 'AccountMonitorLearn*' }) | Should -HaveCount 25
    }

    It 'starts no learning while a hundred are still going' {
        $script:Scope = @(foreach ($n in 1..120) { [pscustomobject]@{ defaultDomainName = "t$n.com"; customerId = "tid-$n"; ContentTypes = @('Audit.Exchange'); Monitor = [pscustomobject]@{} } })
        Mock Get-CIPPAzDataTableEntity { if ($TableName -eq 'AccountMonitorFeed') { foreach ($n in 200..299) { [pscustomobject]@{ PartitionKey = "busy-$n"; RowKey = 'Learning'; Status = 'Learning'; StartedAt = [datetime]::UtcNow.AddMinutes(-5).ToString('o') } } } }
        Start-AuditLogFeedV3
        $script:Started.Where({ $_.OrchestratorName -like 'AccountMonitorLearn*' }) | Should -HaveCount 0
    }

    It 'does not start learning again for a tenant that has learned' {
        $script:Scope = @([pscustomobject]@{ defaultDomainName = 'contoso.com'; customerId = 'tid-1'; ContentTypes = @('Audit.Exchange'); Monitor = [pscustomobject]@{} })
        Mock Get-CIPPAzDataTableEntity { if ($TableName -eq 'AccountMonitorFeed') { [pscustomobject]@{ PartitionKey = 'tid-1'; RowKey = 'Learning'; Status = 'Learned' } } }
        Start-AuditLogFeedV3
        $script:Started.Where({ $_.OrchestratorName -like 'AccountMonitorLearn*' }) | Should -HaveCount 0
    }

    It 'lists 50 tenants a task in one listing run, fanned out by its post-execution as the cycle''s first run' {
        $script:Scope = @(foreach ($n in 1..120) { [pscustomobject]@{ defaultDomainName = "t$n.com"; customerId = "tid-$n"; ContentTypes = @('Audit.Exchange'); Monitor = $null } })
        Start-AuditLogFeedV3
        $Run = $script:Started[0]
        $Run.OrchestratorName | Should -Be 'AuditLogFeedListV3'
        @($Run.Batch.ForEach({ @($_.Tenants).Count })) | Should -Be @(50, 50, 20)
        $Run.Batch[0].FunctionName | Should -Be 'AuditLogFeedListV3'
        $Run.PostExecution.FunctionName | Should -Be 'AuditLogFeedFanOutV3'
        $Run.PostExecution.Parameters.Run | Should -Be 0
        ([datetimeoffset]$Run.PostExecution.Parameters.CycleStartUtc).UtcDateTime | Should -BeLessOrEqual ([datetime]::UtcNow)
    }
}

Describe 'Start-AuditLogFeedV3 unanchored rule check' {
    BeforeEach {
        [Craft.Services.OrchestratorBridge]::ActiveNames.Clear()
        [void][Craft.Services.OrchestratorBridge]::ActiveNames.Add('AuditLogFeedListV3')
        $script:CheckRow = $null
        $Operation = '[{"Property":{"label":"Operation"},"Operator":{"value":"eq"},"Input":{"value":"New-InboxRule"}}]'
        $UserOnly = '[{"Property":{"label":"ObjectId"},"Operator":{"value":"like"},"Input":{"value":"ServicePrincipal_*"}}]'
        $script:RuleRows = @(
            [pscustomobject]@{ RowKey = 'anchored'; Tenants = '[{"value":"AllTenants"}]'; Conditions = $Operation; AlertComment = 'Inbox rules' }
            [pscustomobject]@{ RowKey = 'unanchored'; Tenants = '[{"value":"AllTenants"}]'; Conditions = $UserOnly; AlertComment = 'App actors' }
            [pscustomobject]@{ RowKey = 'disabled'; Tenants = '[{"value":"AllTenants"}]'; Conditions = $UserOnly; Disabled = $true }
        )
        Mock Get-CIPPAzDataTableEntity { if ($TableName -eq 'WebhookRules') { $script:RuleRows } elseif ($TableName -eq 'Config') { $script:CheckRow } }
        Mock Add-CIPPAzDataTableEntity { if ($TableName -eq 'Config') { $script:CheckRow = [pscustomobject]$Entity } }
        Mock Write-LogMessage {}
    }

    It 'raises one alert a day for each enabled rule without an anchor' {
        Start-AuditLogFeedV3
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Alert' }
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Alert' -and $message -like "*'App actors' is skipped*" }
        Start-AuditLogFeedV3
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Alert' }
    }
}
