# Pester tests for Invoke-CippWebhookProcessing - the alert dispatch and dedupe step.
#
# This runs once per MATCHED audit record, so anything it does per call is multiplied by the
# number of alerting records across every tenant in a fan-out. The tenant resolution it needs is
# identical for every record of a tenant, and Get-Tenants has no in-process cache of its own -
# it reads the tenants table twice, filters through the pipeline and sorts the whole list. These
# tests pin that it is resolved once per tenant rather than once per record, and that the memo
# never serves one tenant's entry to another.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $FunctionPath = Join-Path $RepoRoot 'Modules/CIPPCore/Public/Webhooks/Invoke-CIPPWebhookProcessing.ps1'
    Add-Type -Path (Join-Path $RepoRoot 'Shared/CIPPSharp/bin/CIPPSharp.dll')

    function Get-CIPPTable { param($TableName) }
    function Get-CIPPAzDataTableEntity { param($TableName, $Context, $Filter, $Property, $First) }
    function Add-CIPPAzDataTableEntity { param($TableName, $Context, $Entity, [switch]$Force, $OperationType) }
    function Get-Tenants { param([switch]$IncludeErrors, [switch]$IncludeAll) }
    function New-CIPPAlertTemplate { param($format, $Severity, $data, $ActionResults, $CIPPURL, $AlertComment, $CustomSubject, $Tenant, $AuditLogLink, $AlertConfigLink) }
    function Send-CIPPAlert { param($Type, $Title, $HTMLContent, $JSONContent, $TenantFilter, $APIName, $SchemaSource, $InvokingCommand, $AffectedUser, $PsaTicketPriority, $AffectedDevice, $PSAConsolidationKey) }
    function Write-LogMessage { param($API, $tenant, $message, $sev, $LogData) }
    function Set-CIPPSignInState { param($TenantFilter, $User, $AccountEnabled, $APIName, $Headers) }
    function New-GraphGetRequest { param($uri, $tenantid) }
    function Invoke-CIPPBecContainment { param($TenantFilter, $UserId, $UserPrincipalName, $Actions, [switch]$Confirmed, [switch]$Redacted, $Headers, $APIName) }
    function ConvertTo-CIPPODataFilterValue { param([string]$Value, $Type) $Value -replace "'", "''" }

    function New-WebhookData {
        param([string]$Id = 'rec-1', [string]$CreationTime)
        [pscustomobject]@{
            Id                = $Id
            CreationTime      = $CreationTime
            CIPPAction        = $null   # no actions: keeps these tests on the dispatch path only
            CIPPLocationInfo  = $null
            AuditRecord       = '{}'
            CIPPCustomSubject = $null
            ClientIP          = '20.190.144.12'
            ObjectId          = $null
            UserId            = 'user1@contoso.com'
            Userkey           = $null
        }
    }

    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Get-CIPPAlertSeverity.ps1')
    . $FunctionPath
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Webhooks/New-CippAuditLogClaimRow.ps1')

    # Dispatching helper for the event-identity tests: an action is needed so Send-CIPPAlert fires.
    function Invoke-Record {
        param([string]$Id, [string]$CreationTime)
        $Data = New-WebhookData -Id $Id -CreationTime $CreationTime
        $Data.CIPPAction = (ConvertTo-Json -Compress -InputObject @(@{ label = 'Send Webhook'; value = 'generateWebhook' }))
        Invoke-CippWebhookProcessing -TenantFilter 'contoso.com' -Data $Data -CIPPURL 'https://cipp.invalid'
    }
}

Describe 'Invoke-CippWebhookProcessing' {

    BeforeEach {
        # The memo is per tenant and deliberately outlives a call, so it has to be cleared between
        # tests or the second test onwards would never invoke its own Get-Tenants mock.
        $script:WebhookTenantCache = @{}
        $script:TenantCalls = 0
        $script:ClaimedRows = [System.Collections.Generic.List[object]]::new()
        $script:ExistingAuditLog = @()

        Mock -CommandName Get-CIPPTable -MockWith { param($TableName) @{ Context = "ctx:$TableName" } }
        Mock -CommandName Get-CIPPAzDataTableEntity -MockWith { $script:ExistingAuditLog }
        Mock -CommandName Add-CIPPAzDataTableEntity -MockWith {
            param($TableName, $Context, $Entity, [switch]$Force, $OperationType)
            $script:ClaimedRows.Add($Entity)
        }
        Mock -CommandName Get-Tenants -MockWith {
            $script:TenantCalls++
            @(
                [pscustomobject]@{ defaultDomainName = 'contoso.com'; customerId = 'cid-contoso' }
                [pscustomobject]@{ defaultDomainName = 'fabrikam.com'; customerId = 'cid-fabrikam' }
            )
        }
        Mock -CommandName New-CIPPAlertTemplate -MockWith {
            # One 'Title' key serves both $GenerateJSON.Title and $GenerateEmail.title - property
            # access is case-insensitive, and a hash literal rejects the pair as duplicates.
            [pscustomobject]@{
                Title = 'alert'; ButtonUrl = 'https://example.invalid'; ButtonText = 'open'
                htmlcontent = '<p>alert</p>'
            }
        }
        Mock -CommandName Send-CIPPAlert -MockWith { }
        Mock -CommandName Write-LogMessage -MockWith { }
    }

    Context 'tenant resolution memo' {

        It 'resolves the tenant once across many records for the same tenant' {
            foreach ($i in 1..25) {
                Invoke-CippWebhookProcessing -TenantFilter 'contoso.com' -Data (New-WebhookData -Id "rec-$i") -CIPPURL 'https://cipp.invalid'
            }
            $script:TenantCalls | Should -Be 1
        }

        It 'resolves each tenant separately' {
            # Serving one tenant's entry to another would put the wrong domain into the alert
            # title, body and audit-log link.
            Invoke-CippWebhookProcessing -TenantFilter 'contoso.com' -Data (New-WebhookData -Id 'rec-1') -CIPPURL 'https://cipp.invalid'
            Invoke-CippWebhookProcessing -TenantFilter 'fabrikam.com' -Data (New-WebhookData -Id 'rec-2') -CIPPURL 'https://cipp.invalid'
            $script:TenantCalls | Should -Be 2
            $script:WebhookTenantCache['contoso.com'].Tenant.defaultDomainName | Should -Be 'contoso.com'
            $script:WebhookTenantCache['fabrikam.com'].Tenant.defaultDomainName | Should -Be 'fabrikam.com'
        }

        It 're-resolves once the entry has expired' {
            Invoke-CippWebhookProcessing -TenantFilter 'contoso.com' -Data (New-WebhookData -Id 'rec-1') -CIPPURL 'https://cipp.invalid'
            $script:WebhookTenantCache['contoso.com'].Expires = [datetime]::UtcNow.AddMinutes(-1)
            Invoke-CippWebhookProcessing -TenantFilter 'contoso.com' -Data (New-WebhookData -Id 'rec-2') -CIPPURL 'https://cipp.invalid'
            $script:TenantCalls | Should -Be 2
        }

        It 'caches a miss so an unknown tenant is not re-queried per record' {
            foreach ($i in 1..10) {
                Invoke-CippWebhookProcessing -TenantFilter 'unknown.com' -Data (New-WebhookData -Id "rec-$i") -CIPPURL 'https://cipp.invalid'
            }
            $script:TenantCalls | Should -Be 1
            $script:WebhookTenantCache['unknown.com'].Tenant | Should -BeNullOrEmpty
        }

        It 'drops expired entries rather than growing per tenant seen' {
            Invoke-CippWebhookProcessing -TenantFilter 'contoso.com' -Data (New-WebhookData -Id 'rec-1') -CIPPURL 'https://cipp.invalid'
            $script:WebhookTenantCache['contoso.com'].Expires = [datetime]::UtcNow.AddMinutes(-1)
            Invoke-CippWebhookProcessing -TenantFilter 'fabrikam.com' -Data (New-WebhookData -Id 'rec-2') -CIPPURL 'https://cipp.invalid'
            $script:WebhookTenantCache.Keys | Should -Not -Contain 'contoso.com'
            $script:WebhookTenantCache.Keys | Should -Contain 'fabrikam.com'
        }
    }

    Context 'dedupe' {

        It 'skips a record whose claim is refused' {
            # The claim is an Insert without -Force, so a conflict IS the duplicate check. A record
            # already claimed - by another worker or an earlier run - fails here and is dropped.
            Mock -CommandName Add-CIPPAzDataTableEntity -MockWith { throw 'The specified entity already exists.' }
            Invoke-CippWebhookProcessing -TenantFilter 'contoso.com' -Data (New-WebhookData -Id 'rec-1') -CIPPURL 'https://cipp.invalid'
            # Returns before resolving the tenant, so a duplicate costs one failed insert and no more.
            $script:TenantCalls | Should -Be 0
            Should -Invoke Send-CIPPAlert -Times 0 -Exactly
        }

        It 'claims the event before dispatching' {
            Invoke-CippWebhookProcessing -TenantFilter 'contoso.com' -Data (New-WebhookData -Id 'rec-1') -CIPPURL 'https://cipp.invalid'
            @($script:ClaimedRows)[0].RowKey | Should -Be 'rec-1'
            @($script:ClaimedRows)[0].Title | Should -Be 'Processing'
        }

        It 'does not read the table before claiming' {
            # The read that used to precede the claim answered the same question a round trip
            # earlier and could not make it safer - a row can still appear between the two. It cost
            # one extra table read per matched record, 28% of the processing stage under load.
            Invoke-CippWebhookProcessing -TenantFilter 'contoso.com' -Data (New-WebhookData -Id 'rec-1') -CIPPURL 'https://cipp.invalid'
            Should -Invoke Get-CIPPAzDataTableEntity -Times 0 -Exactly
        }
    }

    Context 'storing the audit log row' {

        It 'writes the row itself when no accumulator is supplied' {
            Invoke-CippWebhookProcessing -TenantFilter 'contoso.com' -Data (New-WebhookData -Id 'rec-1') -CIPPURL 'https://cipp.invalid'
            # Claim plus the completed row.
            $script:ClaimedRows.Count | Should -Be 2
            (@($script:ClaimedRows)[-1]).RowKey | Should -Be 'rec-1'
            (@($script:ClaimedRows)[-1]).Data | Should -Not -BeNullOrEmpty
        }

        It 'queues the row instead of writing it when an accumulator is supplied' {
            $Pending = [System.Collections.Generic.List[object]]::new()
            Invoke-CippWebhookProcessing -TenantFilter 'contoso.com' -Data (New-WebhookData -Id 'rec-1') `
                -CIPPURL 'https://cipp.invalid' -PendingAuditLogWrites $Pending
            $Pending.Count | Should -Be 1
            $Pending[0].RowKey | Should -Be 'rec-1'
            $Pending[0].PartitionKey | Should -Be 'contoso.com'
            # Only the claim was written directly.
            $script:ClaimedRows.Count | Should -Be 1
            (@($script:ClaimedRows)[0]).Title | Should -Be 'Processing'
        }

        It 'dispatches the alert before storing the row' {
            # This ordering is the whole point. Storing first meant a crash between the write and
            # the send left a complete-looking row for an alert nobody received - and the claim row
            # makes a retry skip it, so it is lost silently. Sending first means a crash there
            # leaves the alert delivered and only the stored copy missing.
            $script:Sequence = [System.Collections.Generic.List[string]]::new()
            Mock -CommandName Add-CIPPAzDataTableEntity -MockWith {
                param($TableName, $Context, $Entity, [switch]$Force, $OperationType)
                $script:Sequence.Add($(if ($Entity.Title -eq 'Processing') { 'claim' } else { 'store' }))
                $script:ClaimedRows.Add($Entity)
            }
            Mock -CommandName Send-CIPPAlert -MockWith { $script:Sequence.Add('send') }

            $Data = New-WebhookData -Id 'rec-1'
            $Data.CIPPAction = (ConvertTo-Json -Compress -InputObject @(@{ label = 'Send Webhook'; value = 'generateWebhook' }))
            Invoke-CippWebhookProcessing -TenantFilter 'contoso.com' -Data $Data -CIPPURL 'https://cipp.invalid'

            ($script:Sequence -join ',') | Should -Be 'claim,send,store'
        }
    }

    Context 'event identity' {
        # The record Id is not unique over time - Entra sign-in records reuse the same Id for the
        # same user weeks apart - so the claim has to identify the EVENT. The key stays the Id, and
        # the event time stored alongside it decides whether a conflict is a real duplicate.

        BeforeEach {
            $script:Rows = @{}
            $script:ClaimTimestamp = [datetimeoffset]::UtcNow
            Mock -CommandName Add-CIPPAzDataTableEntity -MockWith {
                param($TableName, $Context, $Entity, [switch]$Force, $OperationType)
                $Key = '{0}|{1}' -f $Entity.PartitionKey, $Entity.RowKey
                if (-not $Force -and $script:Rows.ContainsKey($Key)) { throw 'The specified entity already exists.' }
                $script:Rows[$Key] = $Entity
                $script:ClaimedRows.Add($Entity)
            }
            Mock -CommandName Get-CIPPAzDataTableEntity -MockWith {
                param($TableName, $Context, $Filter, $Property, $First)
                @($script:Rows.Values) | Where-Object { $Filter -match "RowKey eq '$([regex]::Escape([string]$_.RowKey))'" } | ForEach-Object {
                    [pscustomobject]@{
                        RowKey            = $_.RowKey
                        EventCreationTime = $_.EventCreationTime
                        Timestamp         = $script:ClaimTimestamp
                    }
                }
            }
        }

        It 'dispatches a second event that reuses an earlier record id' {
            Invoke-Record -Id 'rec-1' -CreationTime '2026-07-01T10:00:00'
            Invoke-Record -Id 'rec-1' -CreationTime '2026-07-22T10:00:00'
            Should -Invoke Send-CIPPAlert -Times 2 -Exactly
            $Claims = @($script:ClaimedRows | Where-Object { $_.Title -eq 'Processing' })
            $Claims.Count | Should -Be 2
            $Claims[0].EventCreationTime | Should -Be '20260701100000'
            $Claims[1].EventCreationTime | Should -Be '20260722100000'
            # The key itself is untouched, so the audit-log link and the Saved Logs lookup still agree.
            @($Claims.RowKey | Select-Object -Unique) | Should -Be 'rec-1'
        }

        It 'skips an event older than the stored claim' {
            # One row per Id, so a re-claim has to be monotonic. Accepting any DIFFERENT stamp would
            # let two same-Id events inside the reconciliation window overwrite each other on every
            # 12h pass and re-alert forever.
            Invoke-Record -Id 'rec-1' -CreationTime '2026-09-22T10:00:00'
            Invoke-Record -Id 'rec-1' -CreationTime '2026-07-01T12:00:00'
            Should -Invoke Send-CIPPAlert -Times 1 -Exactly
            Invoke-Record -Id 'rec-1' -CreationTime '2026-09-22T11:00:00'
            Should -Invoke Send-CIPPAlert -Times 2 -Exactly
        }

        It 'skips a repeat of the same event' {
            Invoke-Record -Id 'rec-1' -CreationTime '2026-07-22T10:00:00'
            Invoke-Record -Id 'rec-1' -CreationTime '2026-07-22T10:00:00'
            Should -Invoke Send-CIPPAlert -Times 1 -Exactly
        }

        It 'skips a repeat against a claim that is still fresh' {
            Invoke-Record -Id 'rec-1' -CreationTime '2026-07-22T10:00:00'
            $script:ClaimTimestamp = [datetimeoffset]::UtcNow.AddDays(-1)
            Invoke-Record -Id 'rec-1' -CreationTime '2026-07-22T10:00:00'
            Should -Invoke Send-CIPPAlert -Times 1 -Exactly
        }

        It 'overwrites a claim older than the reconciliation window' {
            # Claims are never pruned, so without an age limit one stale row owns the key forever.
            Invoke-Record -Id 'rec-1' -CreationTime '2026-07-22T10:00:00'
            $script:ClaimTimestamp = [datetimeoffset]::UtcNow.AddDays(-8)
            Invoke-Record -Id 'rec-1' -CreationTime '2026-07-22T10:00:00'
            Should -Invoke Send-CIPPAlert -Times 2 -Exactly
            Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Info' }
        }

        It 'falls back to the record id alone when the event has no creation time' {
            Invoke-Record -Id 'rec-1'
            Invoke-Record -Id 'rec-1'
            Should -Invoke Send-CIPPAlert -Times 1 -Exactly
            @($script:ClaimedRows | Where-Object { $_.Title -eq 'Processing' })[0].EventCreationTime | Should -Be ''
        }

        It 'carries the event time onto the stored row so the next event can be told apart' {
            # The completed row replaces the claim under the same key; losing the stamp there would
            # make a later event with the same id look like a duplicate again.
            Invoke-Record -Id 'rec-1' -CreationTime '2026-07-22T10:00:00'
            @($script:ClaimedRows)[-1].Data | Should -Not -BeNullOrEmpty
            @($script:ClaimedRows)[-1].EventCreationTime | Should -Be '20260722100000'
        }
    }

    Context 'severity escalation' {

        It 'counts earlier events of the same rule from the event time, however late they arrive' {
            $script:Severities = [System.Collections.Generic.List[string]]::new()
            Mock -CommandName Send-CIPPAlert -MockWith { $script:Severities.Add(($JSONContent | ConvertFrom-Json).Severity) }
            $Pending = [System.Collections.Generic.List[object]]::new()
            foreach ($Minute in 1..3) {
                $Data = New-WebhookData -Id "rec-$Minute" -CreationTime ([datetime]::UtcNow.AddHours(-3).AddMinutes($Minute).ToString('s'))
                $Data.CIPPAction = (ConvertTo-Json -Compress -InputObject @(@{ label = 'Send Webhook'; value = 'generateWebhook' }))
                $Data | Add-Member -NotePropertyMembers @{
                    CIPPRuleId             = 'rule-1'
                    CIPPSeverity           = 'Low'
                    CIPPSeverityEscalation = '{"WindowHours":1,"Steps":[{"Count":2,"Severity":"Medium"},{"Count":3,"Severity":"High"}]}'
                }
                Invoke-CippWebhookProcessing -TenantFilter 'contoso.com' -Data $Data -CIPPURL 'https://cipp.invalid' -PendingAuditLogWrites $Pending
            }
            $script:Severities | Should -Be @('Low', 'Medium', 'High')
            $Pending[2].RuleId | Should -Be 'rule-1'
        }

        It 'raises the PSA ticket priority once the event reaches a step that sets one' {
            $script:Priorities = [System.Collections.Generic.List[string]]::new()
            Mock -CommandName Send-CIPPAlert -MockWith { $script:Priorities.Add([string]$PsaTicketPriority) }
            $Pending = [System.Collections.Generic.List[object]]::new()
            foreach ($Minute in 1..2) {
                $Data = New-WebhookData -Id "rec-$Minute" -CreationTime ([datetime]::UtcNow.AddHours(-3).AddMinutes($Minute).ToString('s'))
                $Data.CIPPAction = (ConvertTo-Json -Compress -InputObject @(@{ label = 'PSA'; value = 'generatePSA' }))
                $Data | Add-Member -NotePropertyMembers @{
                    CIPPRuleId             = 'rule-1'
                    CIPPSeverity           = 'Low'
                    CIPPPsaTicketPriority  = '4'
                    CIPPSeverityEscalation = '{"WindowHours":1,"Steps":[{"Count":2,"Severity":"High","PsaTicketPriority":"1"}]}'
                }
                Invoke-CippWebhookProcessing -TenantFilter 'contoso.com' -Data $Data -CIPPURL 'https://cipp.invalid' -PendingAuditLogWrites $Pending
            }
            $script:Priorities | Should -Be @('4', '1')
        }
    }

    Context 'disable user action' {

        BeforeEach {
            $script:Webhook = $null
            Mock -CommandName Send-CIPPAlert -MockWith { if ($Type -eq 'webhook') { $script:Webhook = $JSONContent } }
            $script:Record = New-WebhookData -Id 'rec-1'
            $script:Record.CIPPAction = (ConvertTo-Json -Compress -InputObject @(@{ value = 'disableUser' }, @{ value = 'generatemail' }, @{ value = 'generatePSA' }, @{ value = 'generateWebhook' }))
        }

        It 'tells the reader when the account could not be disabled' {
            $Failure = 'Failed to set sign-in state for user1@contoso.com. Error: Insufficient privileges to complete the operation.'
            Mock -CommandName Set-CIPPSignInState -MockWith { throw $Failure }
            Invoke-CippWebhookProcessing -TenantFilter 'contoso.com' -Data $script:Record -CIPPURL 'https://cipp.invalid'
            foreach ($Kind in 'html', 'psa') {
                Should -Invoke New-CIPPAlertTemplate -Times 1 -Exactly -ParameterFilter { $format -eq $Kind -and $ActionResults -eq $Failure }
            }
            ([CIPP.CippJson]::ConvertFromJson([string]$script:Webhook)).ActionsTaken | Should -Be $Failure
            ([CIPP.CippJson]::ConvertFromJson([string]$script:ClaimedRows[-1].Data)).ActionsTaken | Should -Be $Failure
        }

        It 'says a synced account is blocked in Entra ID but still needs disabling on-premises' {
            Mock -CommandName Set-CIPPSignInState -MockWith { throw 'Failed to set sign-in state for user1@contoso.com. Error: WARNING: User user1@contoso.com is AD Sync enabled. Please enable/disable in the local AD.' }
            Invoke-CippWebhookProcessing -TenantFilter 'contoso.com' -Data $script:Record -CIPPURL 'https://cipp.invalid'
            ([CIPP.CippJson]::ConvertFromJson([string]$script:Webhook)).ActionsTaken | Should -Be 'Sign-in blocked in Entra ID for user1@contoso.com, but the account is directory-synced: disable it on-premises too or the next sync re-enables it.'
        }

        It 'reports a disabled account once' {
            Mock -CommandName Set-CIPPSignInState -MockWith { 'Successfully set account enabled state to False for user1@contoso.com' }
            Invoke-CippWebhookProcessing -TenantFilter 'contoso.com' -Data $script:Record -CIPPURL 'https://cipp.invalid'
            ([CIPP.CippJson]::ConvertFromJson([string]$script:Webhook)).ActionsTaken | Should -Be 'Successfully set account enabled state to False for user1@contoso.com'
        }
    }

    Context 'BEC Remediate action' {

        BeforeEach {
            $script:Webhook = $null
            Mock -CommandName Send-CIPPAlert -MockWith { if ($Type -eq 'webhook') { $script:Webhook = $JSONContent } }
            Mock -CommandName New-GraphGetRequest -MockWith { [pscustomobject]@{ UserPrincipalName = 'user1@contoso.com' } }
            $script:Record = New-WebhookData -Id 'rec-1'
            $script:Record.CIPPAction = (ConvertTo-Json -Compress -InputObject @(@{ value = 'becremediate' }, @{ value = 'generatemail' }, @{ value = 'generateWebhook' }))
        }

        It 'still sends and saves the alert, with the reason, when the user cannot be looked up' {
            Mock -CommandName New-GraphGetRequest -MockWith { throw "Resource 'user1@contoso.com' does not exist" }
            Mock -CommandName Invoke-CIPPBecContainment -MockWith { }
            Invoke-CippWebhookProcessing -TenantFilter 'contoso.com' -Data $script:Record -CIPPURL 'https://cipp.invalid'
            $Failure = "BEC containment failed for user1@contoso.com: Resource 'user1@contoso.com' does not exist"
            Should -Invoke Send-CIPPAlert -Times 1 -Exactly -ParameterFilter { $Type -eq 'email' }
            ([CIPP.CippJson]::ConvertFromJson([string]$script:Webhook)).ActionsTaken | Should -Be $Failure
            ([CIPP.CippJson]::ConvertFromJson([string]$script:ClaimedRows[-1].Data)).ActionsTaken | Should -Be $Failure
            Should -Invoke Invoke-CIPPBecContainment -Times 0 -Exactly
        }

        It 'looks a guest up by its escaped name' {
            $script:Record.UserId = 'alice_fabrikam.com#EXT#@contoso.onmicrosoft.com'
            Mock -CommandName Invoke-CIPPBecContainment -MockWith { }
            Invoke-CippWebhookProcessing -TenantFilter 'contoso.com' -Data $script:Record -CIPPURL 'https://cipp.invalid'
            Should -Invoke New-GraphGetRequest -Times 1 -Exactly -ParameterFilter { $uri -eq 'https://graph.microsoft.com/beta/users/alice_fabrikam.com%23EXT%23%40contoso.onmicrosoft.com' }
        }

        It 'says Completed only when no step failed (<State>)' -ForEach @(
            @{ State = 'success'; Completed = $true }
            @{ State = 'error'; Completed = $false }
        ) {
            Mock -CommandName Invoke-CIPPBecContainment -MockWith {
                [pscustomobject]@{ Action = 'RevokeSessions'; state = 'success'; resultText = 'Revoked' }
                [pscustomobject]@{ Action = 'DisableAccount'; state = $State; resultText = 'Result' }
            }
            Invoke-CippWebhookProcessing -TenantFilter 'contoso.com' -Data $script:Record -CIPPURL 'https://cipp.invalid'
            $Taken = ([CIPP.CippJson]::ConvertFromJson([string]$script:Webhook)).ActionsTaken
            $Taken | Should -Contain "DisableAccount ($State): Result"
            ($Taken -contains 'Completed BEC Remediate for user1@contoso.com') | Should -Be $Completed
        }
    }

    Context 'alert template rendering' {

        It 'renders the email body only when an action asks for it' {
            # Two renders per alert where one was needed: the html body was built for every matched
            # record regardless of whether any rule wanted an email.
            $Data = New-WebhookData -Id 'rec-1'
            $Data.CIPPAction = (ConvertTo-Json -Compress -InputObject @(@{ label = 'Send Webhook'; value = 'generateWebhook' }))
            Invoke-CippWebhookProcessing -TenantFilter 'contoso.com' -Data $Data -CIPPURL 'https://cipp.invalid'
            Should -Invoke New-CIPPAlertTemplate -Times 1 -Exactly -ParameterFilter { $format -eq 'json' }
            Should -Invoke New-CIPPAlertTemplate -Times 0 -Exactly -ParameterFilter { $format -eq 'html' }
        }

        It 'links every alert, and the saved log, to the saved log and the matching alert''s settings' {
            $script:Webhook = $null
            Mock -CommandName Send-CIPPAlert -MockWith { if ($Type -eq 'webhook') { $script:Webhook = $JSONContent } }
            $Data = New-WebhookData -Id 'threshold-rule 1-a@contoso.com-202610251200'
            $Data | Add-Member -NotePropertyName CIPPRuleId -NotePropertyValue 'rule 1'
            $Data.CIPPAction = (ConvertTo-Json -Compress -InputObject @(@{ value = 'generateWebhook' }, @{ value = 'generatemail' }, @{ value = 'generatePSA' }))
            Invoke-CippWebhookProcessing -TenantFilter 'contoso.com' -Data $Data -CIPPURL 'https://cipp.invalid'
            $LogLink = 'https://cipp.invalid/tenant/administration/audit-logs/log?id=threshold-rule%201-a%40contoso.com-202610251200&tenantFilter=contoso.com'
            $RuleLink = 'https://cipp.invalid/tenant/administration/alert-configuration/alert?id=rule%201'
            $Sent = [CIPP.CippJson]::ConvertFromJson([string]$script:Webhook)
            $Sent.SavedLogUrl | Should -Be $LogLink
            $Sent.AlertConfigurationUrl | Should -Be $RuleLink
            foreach ($Kind in 'html', 'psa') {
                Should -Invoke New-CIPPAlertTemplate -Times 1 -Exactly -ParameterFilter { $format -eq $Kind -and $AuditLogLink -eq $LogLink -and $AlertConfigLink -eq $RuleLink }
            }
        }

        It 'has no settings link for a record no alert rule matched' {
            $script:Webhook = $null
            Mock -CommandName Send-CIPPAlert -MockWith { if ($Type -eq 'webhook') { $script:Webhook = $JSONContent } }
            $Data = New-WebhookData -Id 'rec-1'
            $Data.CIPPAction = (ConvertTo-Json -Compress -InputObject @(@{ value = 'generateWebhook' }))
            Invoke-CippWebhookProcessing -TenantFilter 'contoso.com' -Data $Data -CIPPURL 'https://cipp.invalid'
            ([CIPP.CippJson]::ConvertFromJson([string]$script:Webhook)).AlertConfigurationUrl | Should -BeNullOrEmpty
        }

        It 'still renders the email body when generatemail is requested' {
            $Data = New-WebhookData -Id 'rec-1'
            $Data.CIPPAction = (ConvertTo-Json -Compress -InputObject @(@{ label = 'Send Mail'; value = 'generatemail' }))
            Invoke-CippWebhookProcessing -TenantFilter 'contoso.com' -Data $Data -CIPPURL 'https://cipp.invalid'
            Should -Invoke New-CIPPAlertTemplate -Times 1 -Exactly -ParameterFilter { $format -eq 'html' }
            Should -Invoke Send-CIPPAlert -Times 1 -Exactly -ParameterFilter { $Type -eq 'email' }
        }
    }
}
