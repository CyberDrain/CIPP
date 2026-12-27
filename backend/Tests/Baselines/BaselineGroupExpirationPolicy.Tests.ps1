# GroupExpirationPolicy: the GroupLifecyclePolicy collector caches the tenant's single group lifecycle
# policy, the hook grades it per mode (All and Selected: type, lifetime and the ownerless-groups email as
# a set, plus the named groups for Selected; None: type only, no policy counts as None) and the executor
# POSTs or PATCHes it, then adds and removes Selected groups. These pin the
# definition wiring, the collector's request and row shape, every grading decision and the write shapes.

BeforeAll {
    $script:RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    . (Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public/Helpers/Resolve-CIPPBaselineDirectoryReference.ps1')

    function New-CIPPDbRequest { param($TenantFilter, $Type, $Fields) }
    function Test-CIPPBaselineCacheCollected { param($TenantFilter, $Type) }
    function Add-CIPPDbItem { param($TenantFilter, $Type, $Data, [switch]$AddCount, [switch]$ClearOnEmpty) }
    function New-GraphGetRequest { param($uri, $tenantid, $AsApp, [switch]$ComplexFilter) }
    function New-GraphPOSTRequest { param($uri, $tenantid, $type, $body, $AsApp) }
    function New-GraphBulkRequest { param($Requests, $tenantid, $Version) }
    function Get-CIPPBaselineCacheRows { param($TenantFilter, $Type, $Fields) }
    function Write-LogMessage { param($API, $tenant, $message, $sev) }
    . (Join-Path $script:RepoRoot 'Modules/CIPPDB/Public/DBCache/Set-CIPPDBCacheGroupLifecyclePolicy.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public/PrepareHooks/Get-CIPPBaselineGroupExpirationPolicyState.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public/Executors/Invoke-CIPPBaselineGroupExpirationPolicy.ps1')

    $script:Tenant = 'contoso.onmicrosoft.com'
    $script:Definition = Get-Content (Join-Path $script:RepoRoot 'Config/BaselineStandards/Entra (AAD) Standards/GroupExpirationPolicy.json') -Raw | ConvertFrom-Json

    function script:New-TestItem {
        param($Mode = 'All', $Days = 180, $Emails = 'it@contoso.com', $Groups)
        [PSCustomObject]@{ Variables = [PSCustomObject]@{ managedGroupTypes = [PSCustomObject]@{ label = $Mode; value = $Mode }; groupLifetimeInDays = $Days; alternateNotificationEmails = $Emails; selectedGroups = $Groups } }
    }
    function script:New-Policy {
        param($Type = 'All', $Days = 180, $Emails = 'it@contoso.com', [string[]]$GroupIds = @())
        [PSCustomObject]@{ id = 'policy-1'; managedGroupTypes = $Type; groupLifetimeInDays = $Days; alternateNotificationEmails = $Emails; groupIds = $GroupIds }
    }
    function script:New-Groups {
        @(
            [PSCustomObject]@{ id = 'g-east'; displayName = 'Sales East'; groupTypes = @('Unified') }
            [PSCustomObject]@{ id = 'g-west'; displayName = 'Sales West'; groupTypes = @('Unified') }
            [PSCustomObject]@{ id = 'g-mkt'; displayName = 'Marketing'; groupTypes = @('Unified') }
            [PSCustomObject]@{ id = 'g-sec'; displayName = 'Sales Security'; groupTypes = @() }
        )
    }
    # The engine compares Expected's keys against Current (compare: subset).
    function script:Test-Compliant {
        param($Prepared)
        foreach ($Property in $Prepared.Expected.PSObject.Properties) {
            if ("$($Prepared.Current.($Property.Name))" -cne "$($Property.Value)") { return $false }
        }
        $true
    }
}

Describe 'GroupExpirationPolicy definition' {
    It 'routes to its hook and executor and reads the GroupLifecyclePolicy cache' {
        $script:Definition.name | Should -Be 'GroupExpirationPolicy'
        $script:Definition.prepare | Should -Be 'Get-CIPPBaselineGroupExpirationPolicyState'
        $script:Definition.remediate.executor | Should -Be 'GroupExpirationPolicy'
        $script:Definition.read.cacheType | Should -Be 'GroupLifecyclePolicy'
    }

    It 'requires Entra ID P1' {
        @($script:Definition.requiredCapabilities) | Should -Be @('AAD_PREMIUM', 'AAD_PREMIUM_P2')
    }

    It 'requires the email only in the editor and not for None, so None is not gated on it' {
        $Email = $script:Definition.variables.alternateNotificationEmails
        $Email.required | Should -BeNullOrEmpty
        $Email.omitWhenBlank | Should -BeTrue
        $Email.validators.required | Should -Not -BeNullOrEmpty
        $Email.condition.field | Should -Be 'managedGroupTypes'
        $Email.condition.compareType | Should -Be 'valueNotEq'
        $Email.condition.compareValue | Should -Be 'None'
    }

    It 'offers Selected with free-text group names shown only for Selected' {
        @($script:Definition.variables.managedGroupTypes.options.value) | Should -Be @('All', 'Selected', 'None')
        $Groups = $script:Definition.variables.selectedGroups
        $Groups.type | Should -Be 'textField'
        $Groups.omitWhenBlank | Should -BeTrue
        $Groups.condition.compareType | Should -Be 'valueEq'
        $Groups.condition.compareValue | Should -Be 'Selected'
    }

    It 'defaults the lifetime to 180 days with Graph''s 30-day minimum' {
        $Days = $script:Definition.variables.groupLifetimeInDays
        $Days.type | Should -Be 'number'
        $Days.default | Should -Be 180
        $Days.validators.min.value | Should -Be 30
    }

    It 'registers the GroupLifecyclePolicy cache type for the backend, the frontend and the Graph schedule' {
        foreach ($Path in 'Config/CIPPDBCacheTypes.json', '../frontend/src/data/CIPPDBCacheTypes.json') {
            $Types = Get-Content (Join-Path $script:RepoRoot $Path) -Raw | ConvertFrom-Json
            @($Types.Where({ $_.type -eq 'GroupLifecyclePolicy' })).Count | Should -Be 1
        }
        Get-Content (Join-Path $script:RepoRoot 'Modules/CIPPCore/Public/Get-CIPPDBCacheSchedule.ps1') -Raw | Should -Match "'GroupLifecyclePolicy'"
        Get-Content (Join-Path $script:RepoRoot '../frontend/src/utils/cippdb-cache-categories.js') -Raw | Should -Match '"GroupLifecyclePolicy"'
    }
}

Describe 'Set-CIPPDBCacheGroupLifecyclePolicy' {
    BeforeEach {
        $script:Written = $null
        Mock Write-LogMessage {}
        Mock Add-CIPPDbItem { $script:Written = @($Data) }
    }

    It 'reads the v1.0 policies and writes the policy row' {
        Mock New-GraphGetRequest { @(New-Policy) }
        Set-CIPPDBCacheGroupLifecyclePolicy -TenantFilter $script:Tenant
        Should -Invoke New-GraphGetRequest -Times 1 -Exactly -ParameterFilter { $uri -eq 'https://graph.microsoft.com/v1.0/groupLifecyclePolicies' -and $tenantid -eq $script:Tenant }
        Should -Invoke Add-CIPPDbItem -Times 1 -Exactly -ParameterFilter { $Type -eq 'GroupLifecyclePolicy' -and $AddCount -and $ClearOnEmpty }
        $script:Written.id | Should -Be 'policy-1'
    }

    It 'writes an empty set when the tenant has no policy' {
        Mock New-GraphGetRequest { $null }
        Set-CIPPDBCacheGroupLifecyclePolicy -TenantFilter $script:Tenant
        Should -Invoke Add-CIPPDbItem -Times 1 -Exactly
        @($script:Written).Count | Should -Be 0
    }

    It 'records the groups a selected policy covers' {
        Mock New-GraphGetRequest { @(New-Policy -Type 'Selected') } -ParameterFilter { $uri -like '*groupLifecyclePolicies' }
        Mock New-GraphGetRequest { @([PSCustomObject]@{ id = 'g1' }, [PSCustomObject]@{ id = 'g2' }) } -ParameterFilter { $uri -like '*/groups?*' }
        Mock New-GraphBulkRequest {
            [PSCustomObject]@{ id = 'g1'; status = 200; body = [PSCustomObject]@{ value = @([PSCustomObject]@{ id = 'policy-1' }) } }
            [PSCustomObject]@{ id = 'g2'; status = 200; body = [PSCustomObject]@{ value = @() } }
        }
        Set-CIPPDBCacheGroupLifecyclePolicy -TenantFilter $script:Tenant
        $script:Written[0].groupIds -join ',' | Should -Be 'g1'
    }

    It 'skips the group reads for a policy covering all groups' {
        Mock New-GraphGetRequest { @(New-Policy) }
        Mock New-GraphBulkRequest {}
        Set-CIPPDBCacheGroupLifecyclePolicy -TenantFilter $script:Tenant
        Should -Invoke New-GraphGetRequest -Times 1 -Exactly
        Should -Invoke New-GraphBulkRequest -Times 0 -Exactly
    }
}

Describe 'Get-CIPPBaselineGroupExpirationPolicyState' {
    BeforeEach {
        Mock Test-CIPPBaselineCacheCollected { $true }
        Mock New-CIPPDbRequest { @(New-Policy) }
    }

    It 'reports No Data with a reason when the cache was never collected, so run mode cannot remediate blind' {
        Mock Test-CIPPBaselineCacheCollected { $false }
        $Prepared = Get-CIPPBaselineGroupExpirationPolicyState -Item (New-TestItem) -TenantFilter $script:Tenant
        $Prepared.Current | Should -BeNullOrEmpty
        $Prepared.ConfigError | Should -BeNullOrEmpty
        $Prepared.NoDataReason | Should -Not -BeNullOrEmpty
    }

    It 'flags a config error for a mode it does not offer' {
        $Prepared = Get-CIPPBaselineGroupExpirationPolicyState -Item (New-TestItem -Mode 'Dynamic') -TenantFilter $script:Tenant
        $Prepared.ConfigError | Should -BeTrue
        $Prepared.Current | Should -BeNullOrEmpty
    }

    It 'flags a config error for All or Selected without an email, which Graph would reject' {
        foreach ($Mode in 'All', 'Selected') {
            $Prepared = Get-CIPPBaselineGroupExpirationPolicyState -Item (New-TestItem -Mode $Mode -Emails ' ; ') -TenantFilter $script:Tenant
            $Prepared.ConfigError | Should -BeTrue
            $Prepared.Current | Should -BeNullOrEmpty
        }
    }

    It 'is compliant when the same addresses are stored in another order and case' {
        Mock New-CIPPDbRequest { @(New-Policy -Emails 'Tech@MSP.com;it@contoso.com') }
        $Prepared = Get-CIPPBaselineGroupExpirationPolicyState -Item (New-TestItem -Emails 'it@contoso.com; tech@msp.com') -TenantFilter $script:Tenant
        Test-Compliant $Prepared | Should -BeTrue
    }

    It 'drifts on a different lifetime or a different address' {
        Test-Compliant (Get-CIPPBaselineGroupExpirationPolicyState -Item (New-TestItem -Days 365) -TenantFilter $script:Tenant) | Should -BeFalse
        Test-Compliant (Get-CIPPBaselineGroupExpirationPolicyState -Item (New-TestItem -Emails 'other@contoso.com') -TenantFilter $script:Tenant) | Should -BeFalse
    }

    It 'treats a Selected policy as drift from All' {
        Mock New-CIPPDbRequest { @(New-Policy -Type 'Selected') }
        $Prepared = Get-CIPPBaselineGroupExpirationPolicyState -Item (New-TestItem) -TenantFilter $script:Tenant
        $Prepared.Current.managedGroupTypes | Should -Be 'Selected'
        Test-Compliant $Prepared | Should -BeFalse
    }

    It 'reads a tenant without a policy as None: drift for All, compliant for None' {
        Mock New-CIPPDbRequest { @() }
        Test-Compliant (Get-CIPPBaselineGroupExpirationPolicyState -Item (New-TestItem) -TenantFilter $script:Tenant) | Should -BeFalse
        $Prepared = Get-CIPPBaselineGroupExpirationPolicyState -Item (New-TestItem -Mode 'None' -Emails '') -TenantFilter $script:Tenant
        Test-Compliant $Prepared | Should -BeTrue
        $Prepared.Current.policyId | Should -BeNullOrEmpty
    }

    It 'grades only the type for None, whatever lifetime and email the policy holds' {
        Mock New-CIPPDbRequest { @(New-Policy -Type 'None' -Days 400 -Emails 'x@y.com') }
        $Prepared = Get-CIPPBaselineGroupExpirationPolicyState -Item (New-TestItem -Mode 'None' -Emails '') -TenantFilter $script:Tenant
        @($Prepared.Expected.PSObject.Properties.Name) | Should -Be @('managedGroupTypes')
        Test-Compliant $Prepared | Should -BeTrue
        Mock New-CIPPDbRequest { @(New-Policy -Type 'All') }
        Test-Compliant (Get-CIPPBaselineGroupExpirationPolicyState -Item (New-TestItem -Mode 'None' -Emails '') -TenantFilter $script:Tenant) | Should -BeFalse
    }

    It 'grades selected groups as the Microsoft 365 groups matching the names' {
        Mock Get-CIPPBaselineCacheRows { New-Groups }
        Mock New-CIPPDbRequest { @(New-Policy -Type 'Selected' -GroupIds 'g-west', 'g-east') }
        $Prepared = Get-CIPPBaselineGroupExpirationPolicyState -Item (New-TestItem -Mode 'Selected' -Groups 'Sales*, Nothing*') -TenantFilter $script:Tenant
        $Prepared.Expected.groups | Should -Be 'Sales East, Sales West'
        Test-Compliant $Prepared | Should -BeTrue
        Should -Invoke Get-CIPPBaselineCacheRows -ParameterFilter { $Type -eq 'Groups' }
    }

    It 'refuses to grade a named group that does not exist' {
        Mock Get-CIPPBaselineCacheRows { New-Groups }
        Mock New-CIPPDbRequest { @(New-Policy -Type 'Selected' -GroupIds 'g-west', 'g-east') }
        $Prepared = Get-CIPPBaselineGroupExpirationPolicyState -Item (New-TestItem -Mode 'Selected' -Groups 'Sales*, Nothing') -TenantFilter $script:Tenant
        $Prepared.Current | Should -BeNullOrEmpty
        $Prepared.ConfigError | Should -BeTrue
        $Prepared.NoDataReason | Should -Be "no group named 'Nothing' exists in this tenant"
    }

    It 'drifts when the policy is missing a matching group or holds another one, and hands over the changes' {
        Mock Get-CIPPBaselineCacheRows { New-Groups }
        Mock New-CIPPDbRequest { @(New-Policy -Type 'Selected' -GroupIds 'g-east', 'g-mkt') }
        $Prepared = Get-CIPPBaselineGroupExpirationPolicyState -Item (New-TestItem -Mode 'Selected' -Groups 'Sales*') -TenantFilter $script:Tenant
        $Prepared.Current.groups | Should -Be 'Marketing, Sales East'
        Test-Compliant $Prepared | Should -BeFalse
        @($Prepared.Current.addGroupIds) | Should -Be @('g-west')
        @($Prepared.Current.removeGroupIds) | Should -Be @('g-mkt')
    }

    It 'adds every matching group when the policy still covers all groups' {
        Mock Get-CIPPBaselineCacheRows { New-Groups }
        $Prepared = Get-CIPPBaselineGroupExpirationPolicyState -Item (New-TestItem -Mode 'Selected' -Groups 'Marketing') -TenantFilter $script:Tenant
        Test-Compliant $Prepared | Should -BeFalse
        @($Prepared.Current.addGroupIds) | Should -Be @('g-mkt')
        @($Prepared.Current.removeGroupIds).Count | Should -Be 0
    }

    It 'leaves the groups ungraded when no names are given or none match, so a typo never empties the policy' {
        Mock Get-CIPPBaselineCacheRows { New-Groups }
        Mock New-CIPPDbRequest { @(New-Policy -Type 'Selected' -GroupIds 'g-mkt') }
        foreach ($Names in $null, 'Nothing*') {
            $Prepared = Get-CIPPBaselineGroupExpirationPolicyState -Item (New-TestItem -Mode 'Selected' -Groups $Names) -TenantFilter $script:Tenant
            Test-Compliant $Prepared | Should -BeTrue
            $null -eq $Prepared.Current.PSObject.Properties['addGroupIds'] | Should -BeTrue
        }
    }

    It 'carries the policy id for the executor' {
        (Get-CIPPBaselineGroupExpirationPolicyState -Item (New-TestItem) -TenantFilter $script:Tenant).Current.policyId | Should -Be 'policy-1'
    }
}

Describe 'Invoke-CIPPBaselineGroupExpirationPolicy' {
    BeforeEach {
        $script:Sent = [System.Collections.Generic.List[object]]::new()
        Mock New-GraphPOSTRequest { $script:Sent.Add([PSCustomObject]@{ uri = $uri; type = $type; body = ($body | ConvertFrom-Json) }) }
    }

    It 'creates the policy with all three fields when the tenant has none' {
        Mock New-GraphGetRequest { $null }
        Invoke-CIPPBaselineGroupExpirationPolicy -Remediate ([PSCustomObject]@{ managedGroupTypes = 'All'; groupLifetimeInDays = '180'; alternateNotificationEmails = ' it@contoso.com ; tech@msp.com ' }) -TenantFilter $script:Tenant
        $script:Sent.Count | Should -Be 1
        $script:Sent[0].type | Should -Be 'POST'
        $script:Sent[0].uri | Should -Be 'https://graph.microsoft.com/v1.0/groupLifecyclePolicies'
        $script:Sent[0].body.managedGroupTypes | Should -Be 'All'
        $script:Sent[0].body.groupLifetimeInDays | Should -Be 180
        $script:Sent[0].body.alternateNotificationEmails | Should -Be 'it@contoso.com;tech@msp.com'
    }

    It 'patches the existing policy by id from a live read' {
        Mock New-GraphGetRequest { @(New-Policy -Type 'Selected' -Days 90) }
        Invoke-CIPPBaselineGroupExpirationPolicy -Remediate ([PSCustomObject]@{ managedGroupTypes = 'All'; groupLifetimeInDays = 365; alternateNotificationEmails = 'it@contoso.com' }) -TenantFilter $script:Tenant
        $script:Sent.Count | Should -Be 1
        $script:Sent[0].type | Should -Be 'PATCH'
        $script:Sent[0].uri | Should -Be 'https://graph.microsoft.com/v1.0/groupLifecyclePolicies/policy-1'
        @($script:Sent[0].body.PSObject.Properties.Name | Sort-Object) | Should -Be @('alternateNotificationEmails', 'groupLifetimeInDays', 'managedGroupTypes')
        $script:Sent[0].body.groupLifetimeInDays | Should -Be 365
    }

    It 'switches an existing policy to None with a type-only patch' {
        Mock New-GraphGetRequest { @(New-Policy) }
        Invoke-CIPPBaselineGroupExpirationPolicy -Remediate ([PSCustomObject]@{ managedGroupTypes = 'None'; groupLifetimeInDays = 180 }) -TenantFilter $script:Tenant
        $script:Sent.Count | Should -Be 1
        $script:Sent[0].type | Should -Be 'PATCH'
        @($script:Sent[0].body.PSObject.Properties.Name) | Should -Be @('managedGroupTypes')
        $script:Sent[0].body.managedGroupTypes | Should -Be 'None'
    }

    It 'never creates a policy for None and reports the run as no change' {
        Mock New-GraphGetRequest { $null }
        $Output = Invoke-CIPPBaselineGroupExpirationPolicy -Remediate ([PSCustomObject]@{ managedGroupTypes = 'None'; groupLifetimeInDays = 180 }) -TenantFilter $script:Tenant
        $script:Sent.Count | Should -Be 0
        $Output.Changed | Should -BeFalse
        $null -ne $Output.PSObject.Properties['Changed'] | Should -BeTrue
    }

    It 'refuses a mode it does not offer instead of writing All' {
        Mock New-GraphGetRequest { @(New-Policy) }
        { Invoke-CIPPBaselineGroupExpirationPolicy -Remediate ([PSCustomObject]@{ managedGroupTypes = 'Dynamic'; groupLifetimeInDays = 180; alternateNotificationEmails = 'it@contoso.com' }) -TenantFilter $script:Tenant } | Should -Throw '*unsupported mode*'
        $script:Sent.Count | Should -Be 0
    }

    It 'throws instead of sending a lifetime under 30 days' {
        Mock New-GraphGetRequest { @(New-Policy) }
        { Invoke-CIPPBaselineGroupExpirationPolicy -Remediate ([PSCustomObject]@{ managedGroupTypes = 'All'; groupLifetimeInDays = ''; alternateNotificationEmails = 'it@contoso.com' }) -TenantFilter $script:Tenant } | Should -Throw '*30 days or more*'
        $script:Sent.Count | Should -Be 0
    }

    It 'switches to Selected, then adds the missing matching groups and removes the others' {
        Mock New-GraphGetRequest { @(New-Policy) }
        Mock New-GraphBulkRequest { @($Requests).ForEach({ [PSCustomObject]@{ id = $_.id; status = 204 } }) }
        Invoke-CIPPBaselineGroupExpirationPolicy -Remediate ([PSCustomObject]@{ managedGroupTypes = 'Selected'; groupLifetimeInDays = 180; alternateNotificationEmails = 'it@contoso.com' }) -TenantFilter $script:Tenant -Current ([PSCustomObject]@{ addGroupIds = @('g-west'); removeGroupIds = @('g-mkt') })
        $script:Sent[0].type | Should -Be 'PATCH'
        $script:Sent[0].body.managedGroupTypes | Should -Be 'Selected'
        Should -Invoke New-GraphBulkRequest -Times 1 -Exactly -ParameterFilter {
            $tenantid -eq $script:Tenant -and (@($Requests).ForEach({ "$($_.url) $($_.body.groupId)" }) -join '|') -eq '/groupLifecyclePolicies/policy-1/addGroup g-west|/groupLifecyclePolicies/policy-1/removeGroup g-mkt'
        }
    }

    It 'adds the selected groups to a policy it just created' {
        Mock New-GraphGetRequest { $null }
        Mock New-GraphPOSTRequest { [PSCustomObject]@{ id = 'new-policy' } }
        Mock New-GraphBulkRequest { @($Requests).ForEach({ [PSCustomObject]@{ id = $_.id; status = 204 } }) }
        Invoke-CIPPBaselineGroupExpirationPolicy -Remediate ([PSCustomObject]@{ managedGroupTypes = 'Selected'; groupLifetimeInDays = 180; alternateNotificationEmails = 'it@contoso.com' }) -TenantFilter $script:Tenant -Current ([PSCustomObject]@{ addGroupIds = @('g-east') })
        Should -Invoke New-GraphBulkRequest -Times 1 -Exactly -ParameterFilter { (@($Requests).url -join '|') -eq '/groupLifecyclePolicies/new-policy/addGroup' }
    }

    It 'sends no group changes for All, even with group ids on Current' {
        Mock New-GraphGetRequest { @(New-Policy -Type 'Selected') }
        Mock New-GraphBulkRequest {}
        Invoke-CIPPBaselineGroupExpirationPolicy -Remediate ([PSCustomObject]@{ managedGroupTypes = 'All'; groupLifetimeInDays = 180; alternateNotificationEmails = 'it@contoso.com' }) -TenantFilter $script:Tenant -Current ([PSCustomObject]@{ addGroupIds = @('g-east') })
        Should -Invoke New-GraphBulkRequest -Times 0 -Exactly
    }

    It 'accepts a group change Graph already has, but fails on any other error' {
        Mock New-GraphGetRequest { @(New-Policy -Type 'Selected') }
        $Remediate = [PSCustomObject]@{ managedGroupTypes = 'Selected'; groupLifetimeInDays = 180; alternateNotificationEmails = 'it@contoso.com' }
        $Current = [PSCustomObject]@{ addGroupIds = @('g-east') }
        Mock New-GraphBulkRequest { @($Requests).ForEach({ [PSCustomObject]@{ id = $_.id; status = 400; body = @{ error = @{ message = 'Error in validating lifecycle manangement policy. Error: GroupId x is already present in the policy.' } } } }) }
        { Invoke-CIPPBaselineGroupExpirationPolicy -Remediate $Remediate -TenantFilter $script:Tenant -Current $Current } | Should -Not -Throw
        Mock New-GraphBulkRequest { @($Requests).ForEach({ [PSCustomObject]@{ id = $_.id; status = 403; body = @{ error = @{ message = 'Insufficient privileges' } } } }) }
        { Invoke-CIPPBaselineGroupExpirationPolicy -Remediate $Remediate -TenantFilter $script:Tenant -Current $Current } | Should -Throw '*1 of 1 group changes failed*'
    }

    It 'throws instead of sending All without an email' {
        Mock New-GraphGetRequest { $null }
        { Invoke-CIPPBaselineGroupExpirationPolicy -Remediate ([PSCustomObject]@{ managedGroupTypes = 'All'; groupLifetimeInDays = 180; alternateNotificationEmails = ' ; ' }) -TenantFilter $script:Tenant } | Should -Throw '*notification email*'
        $script:Sent.Count | Should -Be 0
    }
}
