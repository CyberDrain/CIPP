# Copilot spending policy baseline and write helper, including the write order Graph enforces.

BeforeAll {
    $script:RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $Baselines = Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public'
    Add-Type -Path (Join-Path $script:RepoRoot 'Shared/CIPPSharp/bin/CIPPSharp.dll')

    function New-CIPPDbRequest { param($TenantFilter, $Type) }
    function Write-LogMessage { param($API, $tenant, $message, $Sev, $LogData) }
    function Get-CIPPDbItem { param($TenantFilter, $Type, [switch]$CountsOnly) }
    function New-GraphGetRequest { param($uri, $tenantid, $AsApp) }
    function New-GraphPOSTRequest { param($uri, $tenantid, $type, $body, $AsApp, $ContentType, $AddedHeaders, $returnHeaders) }
    function New-GraphBulkRequest { param($tenantid, $Requests) }
    function Resolve-CIPPBaselineDirectoryReference { param($TenantFilter, $Kind, $Reference) }

    . (Join-Path $script:RepoRoot 'Modules/CIPPCore/Public/Get-CIPPIntuneCompareExclusions.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPCore/Public/Compare-CIPPIntuneObject.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPCore/Public/Set-CIPPCopilotSpendingPolicy.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPCore/Public/Get-CIPPCopilotSpendingPolicy.ps1')
    . (Join-Path $Baselines 'Helpers/Get-CIPPBaselineCacheRows.ps1')
    . (Join-Path $Baselines 'Helpers/Test-CIPPBaselineCacheCollected.ps1')
    . (Join-Path $Baselines 'PrepareHooks/Get-CIPPBaselineCopilotSpendingPolicyState.ps1')
    . (Join-Path $Baselines 'Executors/Invoke-CIPPBaselineCopilotSpendingPolicy.ps1')

    $script:Tenant = 'contoso.onmicrosoft.com'
    function ConvertTo-Cached { param([Parameter(ValueFromPipeline = $true)]$InputObject) process { $InputObject | ConvertTo-Json -Depth 20 | ConvertFrom-Json } }
    function Get-Verdict {
        param($Expected, $Current)
        $Projected = [PSCustomObject]@{}
        foreach ($Key in $Expected.PSObject.Properties.Name) { $Projected | Add-Member -NotePropertyName $Key -NotePropertyValue $Current.$Key }
        @(Compare-CIPPIntuneObject -ReferenceObject $Expected -DifferenceObject $Projected | Where-Object { $_ })
    }
    function New-Policy {
        param($Id = 'p1', $Name = 'Default Copilot policy', $Scope = 'allUsers', $PerUser = '4000', $Services = @('cowork', 'workIQ'))
        [PSCustomObject]@{
            id = $Id; displayName = $Name; scope = $Scope; status = 'enabled'; etag = 'W/"1"'
            periodLimit = ''; perUserLimit = $PerUser; billingMethods = @('payAsYouGo')
            enabledServices = $Services; disabledServices = @(); assignedGroups = @()
            alertsEnabled = $false; alertThresholds = ''; recipients = @()
        }
    }
    function New-BaselineItem { param($Variables) [PSCustomObject]@{ Variables = [PSCustomObject]$Variables } }
    $script:Vars = @{ PolicyName = 'CIPP Copilot spending policy'; PeriodLimit = '0'; PerUserLimit = '0'; Services = @(@{ label = 'Cowork'; value = 'cowork' }, @{ label = 'Work IQ'; value = 'workIQ' }) }
}

Describe 'Get-CIPPBaselineCopilotSpendingPolicyState' {
    It 'reports No Data when the cache was never collected' {
        Mock New-CIPPDbRequest { @() }
        Mock Get-CIPPDbItem { $null }
        (Get-CIPPBaselineCopilotSpendingPolicyState -Item (New-BaselineItem $script:Vars) -TenantFilter $script:Tenant).Current | Should -BeNullOrEmpty
    }

    It 'grades a collected tenant with no policy as missing' {
        Mock New-CIPPDbRequest { @() }
        Mock Get-CIPPDbItem { [PSCustomObject]@{ RowKey = 'CopilotSpendingPolicies-Count'; DataCount = 0 } }
        $Prepared = Get-CIPPBaselineCopilotSpendingPolicyState -Item (New-BaselineItem $script:Vars) -TenantFilter $script:Tenant
        $Prepared.Current.policyExists | Should -BeFalse
        (Get-Verdict -Expected $Prepared.Expected -Current $Prepared.Current).Count | Should -BeGreaterThan 0
    }

    It 'uses an existing all-users policy with another name and flags its per-user limit' {
        Mock New-CIPPDbRequest { @((New-Policy -Id 'g1' -Scope 'selectedGroups' -PerUser '0'), (New-Policy) | ConvertTo-Cached) }
        $Prepared = Get-CIPPBaselineCopilotSpendingPolicyState -Item (New-BaselineItem $script:Vars) -TenantFilter $script:Tenant
        $Prepared.Current.policyId | Should -Be 'p1'
        $Verdict = Get-Verdict -Expected $Prepared.Expected -Current $Prepared.Current
        $Verdict.Count | Should -Be 2
        $Prepared.Current.perUserLimit | Should -Be '4000'
    }

    It 'is compliant when limits and services match, regardless of service order' {
        Mock New-CIPPDbRequest { @((New-Policy -PerUser '0' -Services @('workIQ', 'cowork')) | ForEach-Object { $_.periodLimit = '0'; $_ } | ConvertTo-Cached) }
        $Prepared = Get-CIPPBaselineCopilotSpendingPolicyState -Item (New-BaselineItem $script:Vars) -TenantFilter $script:Tenant
        (Get-Verdict -Expected $Prepared.Expected -Current $Prepared.Current).Count | Should -Be 0
    }

    It 'treats a blank limit as unlimited' {
        Mock New-CIPPDbRequest { @((New-Policy -PerUser '') | ConvertTo-Cached) }
        $Vars = $script:Vars.Clone(); $Vars.PeriodLimit = ''; $Vars.PerUserLimit = ''
        $Prepared = Get-CIPPBaselineCopilotSpendingPolicyState -Item (New-BaselineItem $Vars) -TenantFilter $script:Tenant
        (Get-Verdict -Expected $Prepared.Expected -Current $Prepared.Current).Count | Should -Be 0
    }

    It 'grades a group policy by name and its groups, ignoring the all-users policy' {
        Mock New-CIPPDbRequest {
            $Group = (New-Policy -Id 'g1' -Name 'Approved Copilot users' -Scope 'selectedGroups' -PerUser '0') | ForEach-Object { $_.periodLimit = '0'; $_.assignedGroups = @(@{ label = 'Copilot Pilot'; value = 'grp-1' }); $_ }
            @((New-Policy), $Group | ConvertTo-Cached)
        }
        Mock Resolve-CIPPBaselineDirectoryReference { @{ Matches = @{ 'Copilot Pilot' = @([PSCustomObject]@{ id = 'grp-1'; displayName = 'Copilot Pilot' }); 'Finance' = @([PSCustomObject]@{ id = 'grp-2'; displayName = 'Finance' }) }; Failed = @{}; Reason = '' } }
        $Vars = $script:Vars.Clone(); $Vars.PolicyName = 'Approved Copilot users'; $Vars.Scope = @{ label = 'Specific groups'; value = 'selectedGroups' }; $Vars.Groups = 'Copilot Pilot'
        $Prepared = Get-CIPPBaselineCopilotSpendingPolicyState -Item (New-BaselineItem $Vars) -TenantFilter $script:Tenant
        $Prepared.Current.policyId | Should -Be 'g1'
        $Prepared.Expected.assignedGroups | Should -Be 'Copilot Pilot'
        (Get-Verdict -Expected $Prepared.Expected -Current $Prepared.Current).Count | Should -Be 0

        $Vars.Groups = 'Copilot Pilot, Finance'
        $Prepared = Get-CIPPBaselineCopilotSpendingPolicyState -Item (New-BaselineItem $Vars) -TenantFilter $script:Tenant
        $Prepared.Current.assignedGroups | Should -Be 'Copilot Pilot'
        (Get-Verdict -Expected $Prepared.Expected -Current $Prepared.Current).Count | Should -Be 1
        $Prepared.Current.desired.assignedGroups | Should -Be @('grp-1', 'grp-2')
    }

    It 'does not grade another group policy when none has the configured name' {
        Mock New-CIPPDbRequest { @((New-Policy -Id 'g1' -Name 'Someone else' -Scope 'selectedGroups') | ConvertTo-Cached) }
        Mock Resolve-CIPPBaselineDirectoryReference { @{ Matches = @{ 'Copilot Pilot' = @([PSCustomObject]@{ id = 'grp-1'; displayName = 'Copilot Pilot' }) }; Failed = @{}; Reason = '' } }
        $Vars = $script:Vars.Clone(); $Vars.Scope = 'selectedGroups'; $Vars.Groups = 'Copilot Pilot'
        $Prepared = Get-CIPPBaselineCopilotSpendingPolicyState -Item (New-BaselineItem $Vars) -TenantFilter $script:Tenant
        $Prepared.Current.policyExists | Should -BeFalse
    }

    It 'reports a configuration error when no group is named, and No Data when a group is missing' {
        Mock New-CIPPDbRequest { @((New-Policy) | ConvertTo-Cached) }
        $Vars = $script:Vars.Clone(); $Vars.Scope = 'selectedGroups'; $Vars.Groups = ' '
        $Prepared = Get-CIPPBaselineCopilotSpendingPolicyState -Item (New-BaselineItem $Vars) -TenantFilter $script:Tenant
        $Prepared.ConfigError | Should -BeTrue

        Mock Resolve-CIPPBaselineDirectoryReference { @{ Matches = @{ 'Gone' = @() }; Failed = @{}; Missing = @('Gone'); Reason = "the group 'Gone' was not found" } }
        $Vars.Groups = 'Gone'
        $Prepared = Get-CIPPBaselineCopilotSpendingPolicyState -Item (New-BaselineItem $Vars) -TenantFilter $script:Tenant
        $Prepared.Current | Should -BeNullOrEmpty
        $Prepared.NoDataReason | Should -BeLike '*Gone*'
    }

    It 'grades alerts only when thresholds or recipients are configured' {
        Mock New-CIPPDbRequest { @((New-Policy -PerUser '0') | ForEach-Object { $_.periodLimit = '0'; $_ } | ConvertTo-Cached) }
        $Prepared = Get-CIPPBaselineCopilotSpendingPolicyState -Item (New-BaselineItem $script:Vars) -TenantFilter $script:Tenant
        $Prepared.Expected.PSObject.Properties.Name | Should -Not -Contain 'alertThresholds'

        $Vars = $script:Vars.Clone(); $Vars.AlertThresholds = '80%,100%'; $Vars.AlertRecipients = @(@{ label = 'Admin@contoso.com'; value = 'Admin@contoso.com' })
        $Prepared = Get-CIPPBaselineCopilotSpendingPolicyState -Item (New-BaselineItem $Vars) -TenantFilter $script:Tenant
        $Prepared.Expected.alertThresholds | Should -Be '80%, 100%'
        $Prepared.Expected.alertRecipients | Should -Be 'admin@contoso.com'
        (Get-Verdict -Expected $Prepared.Expected -Current $Prepared.Current).Count | Should -Be 3
    }
}

Describe 'Get-CIPPCopilotSpendingPolicy' {
    It 'maps the documented Graph shapes into editable rows' {
        Mock New-GraphGetRequest {
            @(
                [PSCustomObject]@{ '@odata.type' = '#microsoft.graph.selectedGroupsSpendingPolicy'; id = 'p1'; displayName = 'Pilot teams monthly cap'; status = 'enabled'; billingMethods = 'prepaidCredits,payAsYouGo'
                    periodLimit = [PSCustomObject]@{ '@odata.type' = '#microsoft.graph.limitedCostManagementQuantity'; value = 10000; unit = 'copilotCredit' }
                    perUserLimit = [PSCustomObject]@{ '@odata.type' = '#microsoft.graph.unlimitedCostManagementQuantity'; unit = 'copilotCredit' }
                }
                [PSCustomObject]@{ '@odata.type' = '#microsoft.graph.allUsersSpendingPolicy'; id = 'p2'; displayName = 'Tenant wide baseline'; status = 'enabled'; billingMethods = 'notSpecified'
                    periodLimit = [PSCustomObject]@{ '@odata.type' = '#microsoft.graph.unlimitedCostManagementQuantity'; unit = 'copilotCredit' }
                    perUserLimit = [PSCustomObject]@{ '@odata.type' = '#microsoft.graph.limitedCostManagementQuantity'; value = 4000; unit = 'copilotCredit' }
                }
            )
        }
        Mock New-GraphBulkRequest {
            $script:BulkUrls = @($Requests.url)
            @(
                @{ id = 'p1|services'; status = 200; body = @{ value = @(@{ serviceId = 'cowork'; state = 'enabled'; parentEtag = 'W/"7"' }, @{ serviceId = 'workIQ'; state = 'disabled'; parentEtag = 'W/"7"' }) } }
                @{ id = 'p1|alerts'; status = 200; body = @{ isEnabled = $true; thresholds = @(@{ '@odata.type' = '#microsoft.graph.percentageCostManagementAlertThreshold'; value = 80 }, @{ '@odata.type' = '#microsoft.graph.absoluteCostManagementAlertThreshold'; value = 5000 }) } }
                @{ id = 'p1|recipients'; status = 200; body = @{ value = @(@{ id = 'u1'; displayName = 'Alex'; userPrincipalName = 'alex@contoso.com' }) } }
                @{ id = 'p1|groups'; status = 200; body = @{ value = @(@{ id = 'g1'; displayName = 'Pilot' }) } }
                @{ id = 'p2|services'; status = 200; body = @{ value = @(@{ serviceId = 'cowork'; state = 'enabled'; parentEtag = 'W/"3"' }) } }
                @{ id = 'p2|alerts'; status = 404; body = @{ error = @{ message = 'not found' } } }
                @{ id = 'p2|recipients'; status = 404; body = @{ error = @{ message = 'not found' } } }
            )
        }
        $Rows = @(Get-CIPPCopilotSpendingPolicy -TenantFilter $script:Tenant)
        $script:BulkUrls.Where({ $_ -match 'assignedGroups' }).Count | Should -Be 1
        $Rows[0].scope | Should -Be 'selectedGroups'
        $Rows[0].periodLimit | Should -Be '10000'
        $Rows[0].perUserLimit | Should -Be ''
        $Rows[0].perUserLimitText | Should -Be 'Unlimited'
        $Rows[0].billingMethods | Should -Be @('prepaidCredits', 'payAsYouGo')
        $Rows[0].enabledServices | Should -Be @('cowork')
        $Rows[0].disabledServices | Should -Be @('workIQ')
        $Rows[0].alertThresholds | Should -Be '80%, 5000'
        $Rows[0].recipients[0].label | Should -Be 'alex@contoso.com'
        $Rows[0].assignedGroups[0].value | Should -Be 'g1'
        $Rows[0].etag | Should -Be 'W/"7"'
        $Rows[1].scope | Should -Be 'allUsers'
        $Rows[1].billingMethods.Count | Should -Be 0
        $Rows[1].alertsEnabled | Should -BeFalse
        $Rows[1].disabledServices.Count | Should -Be 0
        $Rows[1].recipients.Count | Should -Be 0
    }

    It 'throws when a required child read fails, so the cache keeps its last good rows' {
        Mock New-GraphGetRequest { @([PSCustomObject]@{ '@odata.type' = '#microsoft.graph.allUsersSpendingPolicy'; id = 'p2' }) }
        Mock New-GraphBulkRequest { @(@{ id = 'p2|services'; status = 403; body = @{ error = @{ message = 'denied' } } }) }
        { Get-CIPPCopilotSpendingPolicy -TenantFilter $script:Tenant } | Should -Throw '*denied*'
    }
}

Describe 'Set-CIPPCopilotSpendingPolicy' {
    BeforeEach {
        $script:Calls = [System.Collections.Generic.List[object]]::new()
        Mock New-GraphPOSTRequest {
            $script:Calls.Add([PSCustomObject]@{ Uri = $uri; Type = $type; Body = $body; IfMatch = $AddedHeaders['If-Match'] })
            @{ ETag = "W/`"$($script:Calls.Count + 1)`""; Location = 'https://graph.microsoft.com/beta/copilot/costManagement/spendingPolicies/new1' }
        }
        Mock New-GraphGetRequest { [PSCustomObject]@{ id = 'u-resolved' } }
    }

    It 'creates an all-users policy with limits and services, then wires alerts in Graph order' {
        $Changes = Set-CIPPCopilotSpendingPolicy -TenantFilter $script:Tenant -Current $null -Desired @{
            displayName = 'CIPP Copilot spending policy'; periodLimit = '1000'; perUserLimit = ''; enabledServices = @('cowork')
            alertThresholds = '80%, 5000'; alertsEnabled = $true; recipients = @('admin@contoso.com')
        }
        $script:Calls[0].Type | Should -Be 'POST'
        $script:Calls[0].IfMatch | Should -BeNullOrEmpty
        $Created = $script:Calls[0].Body | ConvertFrom-Json
        $Created.'@odata.type' | Should -Be '#microsoft.graph.allUsersSpendingPolicy'
        $Created.periodLimit.value | Should -Be 1000
        $Created.perUserLimit.'@odata.type' | Should -Be '#microsoft.graph.unlimitedCostManagementQuantity'
        # alert config created disabled, recipient linked, then enabled with thresholds
        $script:Calls[1].Uri | Should -Match 'new1/emailThresholdSettings$'
        ($script:Calls[1].Body | ConvertFrom-Json).isEnabled | Should -BeFalse
        $script:Calls[2].Uri | Should -Match 'recipients/\$ref$'
        ($script:Calls[2].Body | ConvertFrom-Json).'@odata.id' | Should -Match 'users/u-resolved$'
        $Alert = $script:Calls[3].Body | ConvertFrom-Json
        $Alert.isEnabled | Should -BeTrue
        $Alert.thresholds[0].'@odata.type' | Should -Match 'percentage'
        $Alert.thresholds[1].'@odata.type' | Should -Match 'absolute'
        $Alert.thresholds[1].unit | Should -Be 'copilotCredit'
        # every write after the create carries the ETag the previous write returned
        for ($i = 1; $i -lt $script:Calls.Count; $i++) { $script:Calls[$i].IfMatch | Should -Be "W/`"$($i + 1)`"" }
        $Changes[0] | Should -Match 'Created'
    }

    It 'enables a new service before disabling the old one and leaves matching fields alone' {
        $Current = New-Policy -PerUser '0' -Services @('cowork')
        $null = Set-CIPPCopilotSpendingPolicy -TenantFilter $script:Tenant -Current $Current -Desired @{ perUserLimit = '0'; enabledServices = @('workIQ') }
        $script:Calls.Count | Should -Be 2
        $script:Calls[0].Type | Should -Be 'POST'
        $script:Calls[0].Uri | Should -Match 'p1/serviceSettings$'
        $script:Calls[0].IfMatch | Should -Be 'W/"1"'
        $script:Calls[1].Uri | Should -Match 'serviceSettings/cowork$'
        ($script:Calls[1].Body | ConvertFrom-Json).state | Should -Be 'disabled'
        $script:Calls[1].IfMatch | Should -Be 'W/"2"'
    }

    It 'patches only the limits that changed' {
        $null = Set-CIPPCopilotSpendingPolicy -TenantFilter $script:Tenant -Current (New-Policy) -Desired @{ periodLimit = ''; perUserLimit = '500' }
        $script:Calls.Count | Should -Be 1
        $Patch = $script:Calls[0].Body | ConvertFrom-Json
        $Patch.PSObject.Properties.Name | Should -Be @('perUserLimit')
        $Patch.perUserLimit.value | Should -Be 500
    }

    It 'sends the full Azure billing target delegated when pay-as-you-go is added, and other writes app-only' {
        $Current = New-Policy -Services @('cowork')
        $Current.billingMethods = @('prepaidCredits')
        $null = Set-CIPPCopilotSpendingPolicy -TenantFilter $script:Tenant -Current $Current -Desired @{
            billingMethods = @('prepaidCredits', 'payAsYouGo'); billingSubscriptionId = '11111111-2222-3333-4444-555555555555'; billingResourceGroup = 'rg-copilot'; billingRegion = 'UnitedStates'
            enabledServices = @('cowork', 'workIQ')
        }
        $Patch = $script:Calls[0].Body | ConvertFrom-Json
        $Patch.billingMethods | Should -Be 'payAsYouGo,prepaidCredits'
        $Patch.billingInstrument.billingResourceGroup | Should -Be 'rg-copilot'
        Should -Invoke New-GraphPOSTRequest -ParameterFilter { -not $AsApp -and $body -match 'billingInstrument' } -Times 1 -Exactly
        Should -Invoke New-GraphPOSTRequest -ParameterFilter { $AsApp -eq $true -and $uri -match 'serviceSettings$' } -Times 1 -Exactly
    }

    It 'creates a pay-as-you-go policy delegated' {
        $null = Set-CIPPCopilotSpendingPolicy -TenantFilter $script:Tenant -Current $null -Desired @{
            displayName = 'CIPP Copilot spending policy'; enabledServices = @('cowork'); billingMethods = @('payAsYouGo')
            billingSubscriptionId = '11111111-2222-3333-4444-555555555555'; billingResourceGroup = 'rg-copilot'; billingRegion = 'UnitedStates'
        }
        Should -Invoke New-GraphPOSTRequest -ParameterFilter { -not $AsApp -and $type -eq 'POST' -and $body -match 'billingInstrument' } -Times 1 -Exactly
    }

    It 'keeps a prepaid-only create app-only' {
        $null = Set-CIPPCopilotSpendingPolicy -TenantFilter $script:Tenant -Current $null -Desired @{ displayName = 'CIPP Copilot spending policy'; enabledServices = @('cowork'); billingMethods = @('prepaidCredits') }
        Should -Invoke New-GraphPOSTRequest -ParameterFilter { $AsApp -eq $true } -Times 1 -Exactly
    }

    It 'names the missing GDAP role when Microsoft refuses the delegated pay-as-you-go write' {
        Mock New-GraphPOSTRequest { throw 'Access is denied to the requested resource. The user might not have enough permission.' }
        $PayAsYouGo = @{ billingMethods = @('payAsYouGo'); billingSubscriptionId = '11111111-2222-3333-4444-555555555555'; billingResourceGroup = 'rg-copilot'; billingRegion = 'UnitedStates' }
        { Set-CIPPCopilotSpendingPolicy -TenantFilter $script:Tenant -Current $null -Desired ($PayAsYouGo + @{ displayName = 'CIPP Copilot spending policy'; enabledServices = @('cowork') }) } |
            Should -Throw '*Billing Administrator role*Microsoft said: Access is denied*'
        $Current = New-Policy
        $Current.billingMethods = @('prepaidCredits')
        { Set-CIPPCopilotSpendingPolicy -TenantFilter $script:Tenant -Current $Current -Desired $PayAsYouGo } | Should -Throw '*AI Administrator or License Administrator role*'
    }

    It 'reports a missing Azure subscription as not found on the delegated pay-as-you-go write' {
        Mock New-GraphPOSTRequest { throw 'The requested resource does not exist.' }
        $PayAsYouGo = @{ billingMethods = @('payAsYouGo'); billingSubscriptionId = '11111111-2222-3333-4444-555555555555'; billingResourceGroup = 'rg-copilot'; billingRegion = 'UnitedStates' }
        { Set-CIPPCopilotSpendingPolicy -TenantFilter $script:Tenant -Current $null -Desired ($PayAsYouGo + @{ displayName = 'CIPP Copilot spending policy'; enabledServices = @('cowork') }) } |
            Should -Throw '*Azure subscription or resource group*Microsoft said: The requested resource does not exist.*' -ExceptionType ([System.Management.Automation.ItemNotFoundException])
        $Current = New-Policy
        $Current.billingMethods = @('prepaidCredits')
        { Set-CIPPCopilotSpendingPolicy -TenantFilter $script:Tenant -Current $Current -Desired $PayAsYouGo } |
            Should -Throw 'The spending policy, or the Azure subscription*' -ExceptionType ([System.Management.Automation.ItemNotFoundException])
    }

    It 'matches the not-found code in the raw Graph error body' {
        Mock New-GraphPOSTRequest {
            $Exception = [System.Exception]::new('Resource missing')
            $Exception.Data['RawErrorBody'] = '{"error":{"code":"notFound","message":"Resource missing"}}'
            throw $Exception
        }
        $PayAsYouGo = @{ billingMethods = @('payAsYouGo'); billingSubscriptionId = '11111111-2222-3333-4444-555555555555'; billingResourceGroup = 'rg-copilot'; billingRegion = 'UnitedStates' }
        { Set-CIPPCopilotSpendingPolicy -TenantFilter $script:Tenant -Current $null -Desired ($PayAsYouGo + @{ displayName = 'CIPP Copilot spending policy'; enabledServices = @('cowork') }) } |
            Should -Throw '*Azure subscription*Microsoft said: Resource missing' -ExceptionType ([System.Management.Automation.ItemNotFoundException])
    }

    It 'leaves a not-found on an app-only write untranslated' {
        Mock New-GraphPOSTRequest { throw 'The requested resource does not exist.' }
        { Set-CIPPCopilotSpendingPolicy -TenantFilter $script:Tenant -Current (New-Policy) -Desired @{ perUserLimit = '10' } } |
            Should -Throw 'The requested resource does not exist.'
    }

    It 'adds groups before removing them on a group-scoped policy' {
        $Current = New-Policy -Scope 'selectedGroups'
        $Current.assignedGroups = @(@{ label = 'Old'; value = 'g-old' })
        $null = Set-CIPPCopilotSpendingPolicy -TenantFilter $script:Tenant -Current $Current -Desired @{ assignedGroups = @('g-new') }
        $script:Calls[0].Type | Should -Be 'POST'
        $script:Calls[1].Type | Should -Be 'DELETE'
        $script:Calls[1].Uri | Should -Match 'assignedGroups/g-old/\$ref$'
    }

    It 'disables alerts before removing the last recipient' {
        $Current = New-Policy
        $Current.alertsEnabled = $true
        $Current.recipients = @(@{ label = 'admin@contoso.com'; value = 'u1' })
        $null = Set-CIPPCopilotSpendingPolicy -TenantFilter $script:Tenant -Current $Current -Desired @{ alertsEnabled = $false; recipients = @() }
        ($script:Calls[0].Body | ConvertFrom-Json).isEnabled | Should -BeFalse
        $script:Calls[1].Type | Should -Be 'DELETE'
    }

    It 'refuses alert emails with no recipient before any write' {
        { Set-CIPPCopilotSpendingPolicy -TenantFilter $script:Tenant -Current $null -Desired @{ displayName = 'CIPP Copilot spending policy'; enabledServices = @('cowork'); alertsEnabled = $true } } | Should -Throw -ExceptionType ([System.ArgumentException])
        $Current = New-Policy
        $Current.alertsEnabled = $true
        $Current.recipients = @(@{ label = 'admin@contoso.com'; value = 'u1' })
        { Set-CIPPCopilotSpendingPolicy -TenantFilter $script:Tenant -Current $Current -Desired @{ perUserLimit = '250'; recipients = @() } } | Should -Throw -ExceptionType ([System.ArgumentException])
        $script:Calls.Count | Should -Be 0
    }

    It 'matches a recipient by UPN without a directory lookup' {
        $Current = New-Policy
        $Current.recipients = @(@{ label = 'Admin@contoso.com'; value = 'u1' })
        $null = Set-CIPPCopilotSpendingPolicy -TenantFilter $script:Tenant -Current $Current -Desired @{ recipients = @('admin@contoso.com') }
        $script:Calls.Count | Should -Be 0
        Should -Invoke New-GraphGetRequest -Times 0
    }

    It 'names the steps already applied when a later write fails' {
        Mock New-GraphPOSTRequest {
            if ($uri -match 'assignedGroups') { throw 'Access is denied to the requested resource.' }
            @{ ETag = 'W/"2"'; Location = "/licensing/costManagement/spendingPolicies('new1')" }
        }
        { Set-CIPPCopilotSpendingPolicy -TenantFilter $script:Tenant -Current $null -Desired @{ displayName = 'CIPP Test Spending Policy'; scope = 'selectedGroups'; enabledServices = @('cowork'); assignedGroups = @('g1') } } |
            Should -Throw '*denied*already applied: Created spending policy*'
    }

    It 'rejects bad input as an ArgumentException before any write' {
        { Set-CIPPCopilotSpendingPolicy -TenantFilter $script:Tenant -Current (New-Policy) -Desired @{ perUserLimit = 'lots' } } | Should -Throw -ExceptionType ([System.ArgumentException])
        { Set-CIPPCopilotSpendingPolicy -TenantFilter $script:Tenant -Current (New-Policy) -Desired @{ alertThresholds = '150%' } } | Should -Throw -ExceptionType ([System.ArgumentException])
        { Set-CIPPCopilotSpendingPolicy -TenantFilter $script:Tenant -Current (New-Policy) -Desired @{ enabledServices = @() } } | Should -Throw -ExceptionType ([System.ArgumentException])
        # Graph rejects a percentage of an unlimited or zero monthly limit
        { Set-CIPPCopilotSpendingPolicy -TenantFilter $script:Tenant -Current (New-Policy) -Desired @{ alertThresholds = '80%' } } | Should -Throw -ExceptionType ([System.ArgumentException])
        { Set-CIPPCopilotSpendingPolicy -TenantFilter $script:Tenant -Current (New-Policy) -Desired @{ periodLimit = '0'; alertThresholds = '80%' } } | Should -Throw -ExceptionType ([System.ArgumentException])
        { Set-CIPPCopilotSpendingPolicy -TenantFilter $script:Tenant -Current (New-Policy) -Desired @{ displayName = 'Too-short' } } | Should -Throw -ExceptionType ([System.ArgumentException])
        { Set-CIPPCopilotSpendingPolicy -TenantFilter $script:Tenant -Current ((New-Policy) | ForEach-Object { $_.billingMethods = @(); $_ }) -Desired @{ billingMethods = @('payAsYouGo') } } | Should -Throw -ExceptionType ([System.ArgumentException])
        $script:Calls.Count | Should -Be 0
    }
}

Describe 'Invoke-CIPPBaselineCopilotSpendingPolicy' {
    BeforeEach {
        Mock Set-CIPPCopilotSpendingPolicy { @() }
    }
    BeforeAll {
        function Get-CIPPCopilotSpendingPolicy { param($TenantFilter) }
    }

    It 'only names the policy when it has to create one' {
        Mock Get-CIPPCopilotSpendingPolicy { @(New-Policy) }
        $Current = [PSCustomObject]@{ policyId = 'p1'; desired = @{ policyName = 'CIPP Copilot spending policy'; periodLimit = '0'; perUserLimit = '0'; enabledServices = @('cowork'); alertThresholds = ''; recipients = @() } }
        Invoke-CIPPBaselineCopilotSpendingPolicy -Remediate $null -TenantFilter $script:Tenant -Current $Current
        Should -Invoke Set-CIPPCopilotSpendingPolicy -ParameterFilter { $Current.id -eq 'p1' -and -not $Desired.ContainsKey('displayName') -and -not $Desired.ContainsKey('alertThresholds') }
    }

    It 'creates an all-users policy when the tenant has none' {
        Mock Get-CIPPCopilotSpendingPolicy { @() }
        $Current = [PSCustomObject]@{ policyId = $null; desired = @{ policyName = 'CIPP Copilot spending policy'; periodLimit = '0'; perUserLimit = '0'; enabledServices = @('cowork'); alertThresholds = '80%'; recipients = @('admin@contoso.com') } }
        Invoke-CIPPBaselineCopilotSpendingPolicy -Remediate $null -TenantFilter $script:Tenant -Current $Current
        Should -Invoke Set-CIPPCopilotSpendingPolicy -ParameterFilter { $null -eq $Current -and $Desired.displayName -eq 'CIPP Copilot spending policy' -and $Desired.scope -eq 'allUsers' -and $Desired.alertsEnabled -and $Desired.recipients -contains 'admin@contoso.com' -and -not $Desired.ContainsKey('assignedGroups') }
    }

    It 'creates a group policy with its groups, and keeps the groups in step on an existing one' {
        Mock Get-CIPPCopilotSpendingPolicy { @() }
        $Current = [PSCustomObject]@{ policyId = $null; desired = @{ policyName = 'Approved Copilot users'; scope = 'selectedGroups'; assignedGroups = @('grp-1'); periodLimit = '0'; perUserLimit = '0'; enabledServices = @('cowork'); alertThresholds = ''; recipients = @() } }
        Invoke-CIPPBaselineCopilotSpendingPolicy -Remediate $null -TenantFilter $script:Tenant -Current $Current
        Should -Invoke Set-CIPPCopilotSpendingPolicy -ParameterFilter { $null -eq $Current -and $Desired.scope -eq 'selectedGroups' -and $Desired.assignedGroups -contains 'grp-1' }

        Mock Get-CIPPCopilotSpendingPolicy { @(New-Policy -Id 'g1' -Scope 'selectedGroups') }
        $Current.policyId = 'g1'
        Invoke-CIPPBaselineCopilotSpendingPolicy -Remediate $null -TenantFilter $script:Tenant -Current $Current
        Should -Invoke Set-CIPPCopilotSpendingPolicy -ParameterFilter { $Current.id -eq 'g1' -and -not $Desired.ContainsKey('scope') -and $Desired.assignedGroups -contains 'grp-1' }
    }
}
