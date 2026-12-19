# GroupExpirationPolicy: the GroupLifecyclePolicy collector caches the tenant's single group lifecycle
# policy, the hook grades it per mode (All: type, lifetime and the ownerless-groups email as a set;
# None: type only, no policy counts as None) and the executor POSTs or PATCHes it. These pin the
# definition wiring, the collector's request and row shape, every grading decision and the write shapes.

BeforeAll {
    $script:RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    function New-CIPPDbRequest { param($TenantFilter, $Type, $Fields) }
    function Test-CIPPBaselineCacheCollected { param($TenantFilter, $Type) }
    function Add-CIPPDbItem { param($TenantFilter, $Type, $Data, [switch]$AddCount, [switch]$ClearOnEmpty) }
    function New-GraphGetRequest { param($uri, $tenantid, $AsApp) }
    function New-GraphPOSTRequest { param($uri, $tenantid, $type, $body, $AsApp) }
    function Write-LogMessage { param($API, $tenant, $message, $sev) }
    . (Join-Path $script:RepoRoot 'Modules/CIPPDB/Public/DBCache/Set-CIPPDBCacheGroupLifecyclePolicy.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public/PrepareHooks/Get-CIPPBaselineGroupExpirationPolicyState.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public/Executors/Invoke-CIPPBaselineGroupExpirationPolicy.ps1')

    $script:Tenant = 'contoso.onmicrosoft.com'
    $script:Definition = Get-Content (Join-Path $script:RepoRoot 'Config/BaselineStandards/Entra (AAD) Standards/GroupExpirationPolicy.json') -Raw | ConvertFrom-Json

    function script:New-TestItem {
        param($Mode = 'All', $Days = 180, $Emails = 'it@contoso.com')
        [PSCustomObject]@{ Variables = [PSCustomObject]@{ managedGroupTypes = [PSCustomObject]@{ label = $Mode; value = $Mode }; groupLifetimeInDays = $Days; alternateNotificationEmails = $Emails } }
    }
    function script:New-Policy {
        param($Type = 'All', $Days = 180, $Emails = 'it@contoso.com')
        [PSCustomObject]@{ id = 'policy-1'; managedGroupTypes = $Type; groupLifetimeInDays = $Days; alternateNotificationEmails = $Emails }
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

    It 'requires the email only in the editor and only for All, so None is not gated on it' {
        $Email = $script:Definition.variables.alternateNotificationEmails
        $Email.required | Should -BeNullOrEmpty
        $Email.omitWhenBlank | Should -BeTrue
        $Email.validators.required | Should -Not -BeNullOrEmpty
        $Email.condition.field | Should -Be 'managedGroupTypes'
        $Email.condition.compareValue | Should -Be 'All'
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

    It 'flags a config error for a mode it does not offer, such as an imported Selected' {
        $Prepared = Get-CIPPBaselineGroupExpirationPolicyState -Item (New-TestItem -Mode 'Selected') -TenantFilter $script:Tenant
        $Prepared.ConfigError | Should -BeTrue
        $Prepared.Current | Should -BeNullOrEmpty
    }

    It 'flags a config error for All without an email, which Graph would reject' {
        $Prepared = Get-CIPPBaselineGroupExpirationPolicyState -Item (New-TestItem -Emails ' ; ') -TenantFilter $script:Tenant
        $Prepared.ConfigError | Should -BeTrue
        $Prepared.Current | Should -BeNullOrEmpty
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
        { Invoke-CIPPBaselineGroupExpirationPolicy -Remediate ([PSCustomObject]@{ managedGroupTypes = 'Selected'; groupLifetimeInDays = 180; alternateNotificationEmails = 'it@contoso.com' }) -TenantFilter $script:Tenant } | Should -Throw '*unsupported mode*'
        $script:Sent.Count | Should -Be 0
    }

    It 'throws instead of sending All without an email' {
        Mock New-GraphGetRequest { $null }
        { Invoke-CIPPBaselineGroupExpirationPolicy -Remediate ([PSCustomObject]@{ managedGroupTypes = 'All'; groupLifetimeInDays = 180; alternateNotificationEmails = ' ; ' }) -TenantFilter $script:Tenant } | Should -Throw '*notification email*'
        $script:Sent.Count | Should -Be 0
    }
}
