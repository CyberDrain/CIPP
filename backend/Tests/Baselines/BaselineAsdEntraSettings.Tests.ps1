# ASD Blueprint Entra settings: the default cross-tenant access baseline, the external identities
# policy definition, and the options added to EnableAppConsentRequests, MailContacts and
# M365GroupGuestSettings. Pins the grades (targeted cross-tenant rules read as custom, only an
# explicit off disables app consent requests, blank options stay ungraded) and the write shapes
# (privacyProfile always carries both halves and never a null).

BeforeAll {
    $script:RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $Baselines = Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public'
    if (-not ('CIPP.CippJson' -as [type])) {
        Add-Type -Path (Join-Path $script:RepoRoot 'Shared/CIPPSharp/bin/CIPPSharp.dll')
    }

    function Get-CIPPBaselineCacheRows { param($TenantFilter, $Type, $Fields) }
    function Test-CIPPBaselineCacheCollected { param($TenantFilter, $Type) }
    function Resolve-CIPPBaselineDirectoryReference { param($TenantFilter, $Kind, $Reference) }
    function Write-LogMessage { param($API, $tenant, $message, $Sev, $headers) }
    function New-GraphGetRequest { param($uri, $tenantid, $AsApp) }
    function New-GraphPostRequest { param($uri, $tenantid, $type, $body, $AsApp, $ContentType) }

    foreach ($Name in 'CrossTenantDefaultAccess', 'EnableAppConsentRequests', 'MailContacts', 'M365GroupGuestSettings') {
        . (Join-Path $Baselines "PrepareHooks/Get-CIPPBaseline${Name}State.ps1")
    }
    foreach ($Name in 'CrossTenantPartner', 'EnableAppConsentRequests', 'MailContacts', 'M365GroupGuestSettings') {
        . (Join-Path $Baselines "Executors/Invoke-CIPPBaseline${Name}.ps1")
    }
    . (Join-Path $script:RepoRoot 'Modules/CIPPCore/Public/Set-CIPPCrossTenantAccess.ps1')
    . (Join-Path $Baselines 'Helpers/Set-CIPPBaselineGroupUnifiedSetting.ps1')

    $script:Tenant = 'contoso.onmicrosoft.com'
    $script:Definitions = Join-Path $script:RepoRoot 'Config/BaselineStandards'
    function ConvertTo-Cached { param([Parameter(ValueFromPipeline = $true)]$InputObject) process { $InputObject | ConvertTo-Json -Depth 20 | ConvertFrom-Json } }
    function New-Access { param($Access, $User = 'AllUsers', $App = 'AllApplications') @{ usersAndGroups = @{ accessType = $Access; targets = @(@{ target = $User }) }; applications = @{ accessType = $Access; targets = @(@{ target = $App }) } } }
}

Describe 'CrossTenantDefaultAccess' {
    BeforeEach {
        Mock Get-CIPPBaselineCacheRows { @(@{
                    b2bCollaborationInbound  = New-Access 'allowed'
                    b2bCollaborationOutbound = New-Access 'blocked'
                    b2bDirectConnectInbound  = New-Access 'blocked' -User 'group-id'
                    tenantRestrictions       = New-Access 'blocked'
                } | ConvertTo-Cached) }
    }

    It 'reads all-users/all-apps access as allowed or blocked and targeted access as custom, grading only configured settings' {
        $Prepared = Get-CIPPBaselineCrossTenantDefaultAccessState -TenantFilter $script:Tenant -Item ([PSCustomObject]@{ Variables = [PSCustomObject]@{
                    b2bCollaborationInbound = [PSCustomObject]@{ label = 'Block all'; value = 'blocked' }
                    b2bCollaborationOutbound = 'blocked'
                    b2bDirectConnectInbound = 'blocked'
                    tenantRestrictions = 'blocked'
                } })
        @($Prepared.Expected.PSObject.Properties.Name) | Should -Be @('b2bCollaborationInbound', 'b2bCollaborationOutbound', 'b2bDirectConnectInbound', 'tenantRestrictions')
        $Prepared.Current.b2bCollaborationInbound | Should -Be 'allowed'
        $Prepared.Current.b2bCollaborationOutbound | Should -Be 'blocked'
        $Prepared.Current.b2bDirectConnectInbound | Should -Be 'custom'
        $Prepared.Current.tenantRestrictions | Should -Be 'blocked'
    }

    It 'is a configuration error with nothing configured and No Data without a cached policy' {
        $Empty = Get-CIPPBaselineCrossTenantDefaultAccessState -TenantFilter $script:Tenant -Item ([PSCustomObject]@{ Variables = [PSCustomObject]@{} })
        $Empty.Current | Should -BeNullOrEmpty
        $Empty.ConfigError | Should -BeTrue
        Mock Get-CIPPBaselineCacheRows { @() }
        $NoData = Get-CIPPBaselineCrossTenantDefaultAccessState -TenantFilter $script:Tenant -Item ([PSCustomObject]@{ Variables = [PSCustomObject]@{ tenantRestrictions = 'blocked' } })
        $NoData.Current | Should -BeNullOrEmpty
        $NoData.ConfigError | Should -BeNullOrEmpty
    }

    It 'patches the default policy app-only with all-users/all-apps bodies, tenant restrictions included' {
        $script:Posts = [System.Collections.Generic.List[object]]::new()
        Mock New-GraphPostRequest { $script:Posts.Add([PSCustomObject]@{ uri = $uri; type = $type; body = $body; AsApp = $AsApp }) }
        Invoke-CIPPBaselineCrossTenantPartner -TenantFilter $script:Tenant -Current $null -Remediate ([PSCustomObject]@{ b2bCollaborationInbound = 'blocked'; tenantRestrictions = 'blocked' })
        $script:Posts.Count | Should -Be 1
        $script:Posts[0].uri | Should -Be 'https://graph.microsoft.com/v1.0/policies/crossTenantAccessPolicy/default'
        $script:Posts[0].type | Should -Be 'PATCH'
        $script:Posts[0].AsApp | Should -BeTrue
        $Body = $script:Posts[0].body | ConvertFrom-Json
        @($Body.PSObject.Properties.Name | Sort-Object) | Should -Be @('b2bCollaborationInbound', 'tenantRestrictions')
        $Body.tenantRestrictions.usersAndGroups.accessType | Should -Be 'blocked'
        $Body.tenantRestrictions.applications.targets[0].target | Should -Be 'AllApplications'
    }

    It 'points the definition at the shared writer with every setting optional' {
        $Definition = Get-Content (Join-Path $script:Definitions 'Entra (AAD) Standards/CrossTenantDefaultAccess.json') -Raw | ConvertFrom-Json
        $Definition.remediate.executor | Should -Be 'CrossTenantPartner'
        $Definition.remediate.PSObject.Properties['partnerTenantId'] | Should -BeNullOrEmpty
        foreach ($Variable in $Definition.variables.PSObject.Properties) { $Variable.Value.omitWhenBlank | Should -BeTrue }
    }
}

Describe 'ExternalIdentitiesPolicy definition' {
    It 'grades and writes the same switch, app-only on the beta policy' {
        $Definition = Get-Content (Join-Path $script:Definitions 'Entra (AAD) Standards/ExternalIdentitiesPolicy.json') -Raw | ConvertFrom-Json
        $Definition.read.cacheType | Should -Be 'ExternalIdentitiesPolicy'
        $Definition.expected.allowExternalIdentitiesToLeave | Should -Be '%allowExternalIdentitiesToLeave%'
        $Definition.remediate.requests[0].uri | Should -Be 'policies/externalIdentitiesPolicy'
        $Definition.remediate.requests[0].body.allowExternalIdentitiesToLeave | Should -Be '%allowExternalIdentitiesToLeave%'
        $Definition.remediate.requests[0].PSObject.Properties['asApp'] | Should -BeNullOrEmpty
        $Definition.variables.allowExternalIdentitiesToLeave.default | Should -BeTrue
    }
}

Describe 'EnableAppConsentRequests Enabled switch' {
    BeforeEach {
        Mock Get-CIPPBaselineCacheRows { @(@{ isEnabled = $true; reviewers = @(@{ query = '/v1.0/users/someone@contoso.com' }) } | ConvertTo-Cached) }
    }

    It 'grades only the workflow being off when switched off' {
        $Prepared = Get-CIPPBaselineEnableAppConsentRequestsState -TenantFilter $script:Tenant -Item ([PSCustomObject]@{ Variables = [PSCustomObject]@{ Enabled = $false } })
        @($Prepared.Expected.PSObject.Properties.Name) | Should -Be @('appConsentRequestsEnabled')
        $Prepared.Expected.appConsentRequestsEnabled | Should -BeFalse
        $Prepared.Current.appConsentRequestsEnabled | Should -BeTrue
    }

    It 'keeps enabling and grading reviewers for baselines saved without the switch' {
        $Prepared = Get-CIPPBaselineEnableAppConsentRequestsState -TenantFilter $script:Tenant -Item ([PSCustomObject]@{ Variables = [PSCustomObject]@{} })
        $Prepared.Expected.appConsentRequestsEnabled | Should -BeTrue
        $Prepared.Current.missingReviewerRoles | Should -Be @('Global Administrator')
    }

    It 'turns the live policy off and keeps its reviewers' {
        Mock New-GraphGetRequest { @{ isEnabled = $true; notifyReviewers = $true; remindersEnabled = $true; requestDurationInDays = 30; reviewers = @(@{ query = '/v1.0/users/keepme@contoso.com'; queryType = 'MicrosoftGraph'; queryRoot = 'null' }) } | ConvertTo-Cached }
        Mock New-GraphPostRequest { }
        Invoke-CIPPBaselineEnableAppConsentRequests -Remediate ([PSCustomObject]@{ enabled = $false; reviewerRoles = @() }) -TenantFilter $script:Tenant -Current $null
        Should -Invoke New-GraphPostRequest -Times 1 -Exactly -ParameterFilter {
            $type -eq 'PUT' -and $body -match '"isEnabled":\s*false' -and $body -match 'keepme@contoso.com' -and $body -notmatch '62e90394'
        }
    }
}

Describe 'MailContacts privacy statement URL' {
    BeforeEach {
        Mock Get-CIPPBaselineCacheRows { @(@{ id = 'org-id'; privacyProfile = @{ contactEmail = 'privacy@contoso.com'; statementUrl = $null } } | ConvertTo-Cached) }
        $script:Posts = [System.Collections.Generic.List[object]]::new()
        Mock New-GraphPostRequest { $script:Posts.Add($body) }
    }

    It 'grades the configured statement URL against the privacy profile' {
        $Prepared = Get-CIPPBaselineMailContactsState -TenantFilter $script:Tenant -Item ([PSCustomObject]@{ Variables = [PSCustomObject]@{ PrivacyStatementUrl = 'https://contoso.com/privacy' } })
        @($Prepared.Expected.PSObject.Properties.Name) | Should -Be @('privacyStatementUrl')
        $Prepared.Expected.privacyStatementUrl | Should -Be 'https://contoso.com/privacy'
        $Prepared.Current.privacyStatementUrl | Should -Be ''
    }

    It 'resends the live contact with a new statement URL and leaves an empty half out' {
        Mock New-GraphGetRequest { @{ privacyProfile = @{ contactEmail = 'privacy@contoso.com'; statementUrl = $null } } | ConvertTo-Cached }
        Invoke-CIPPBaselineMailContacts -TenantFilter $script:Tenant -Current ([PSCustomObject]@{ organizationId = 'org-id' }) -Remediate ([PSCustomObject]@{ privacyStatementUrl = 'https://contoso.com/privacy' })
        $Privacy = ($script:Posts[0] | ConvertFrom-Json).privacyProfile
        $Privacy.contactEmail | Should -Be 'privacy@contoso.com'
        $Privacy.statementUrl | Should -Be 'https://contoso.com/privacy'

        Mock New-GraphGetRequest { @{ privacyProfile = @{ contactEmail = $null; statementUrl = $null } } | ConvertTo-Cached }
        Invoke-CIPPBaselineMailContacts -TenantFilter $script:Tenant -Current ([PSCustomObject]@{ organizationId = 'org-id' }) -Remediate ([PSCustomObject]@{ generalContact = 'new@contoso.com' })
        @(($script:Posts[1] | ConvertFrom-Json).privacyProfile.PSObject.Properties.Name) | Should -Be @('contactEmail')
    }

    It 'does not read the privacy profile when neither privacy field is configured' {
        Mock New-GraphGetRequest { }
        Invoke-CIPPBaselineMailContacts -TenantFilter $script:Tenant -Current ([PSCustomObject]@{ organizationId = 'org-id' }) -Remediate ([PSCustomObject]@{ techContact = 'tech@contoso.com' })
        Should -Invoke New-GraphGetRequest -Times 0
        $script:Posts[0] | Should -Not -Match 'privacyProfile'
    }
}

Describe 'M365GroupGuestSettings AllowToAddGuests' {
    BeforeEach {
        Mock Start-Sleep { }
        Mock Test-CIPPBaselineCacheCollected { $true }
        Mock Get-CIPPBaselineCacheRows { @(@{ id = 'setting-id'; displayName = 'Group.Unified'; values = @(
                        @{ name = 'AllowGuestsToBeGroupOwner'; value = 'false' },
                        @{ name = 'AllowGuestsToAccessGroups'; value = 'True' },
                        @{ name = 'AllowToAddGuests'; value = 'True' }
                    ) } | ConvertTo-Cached) }
    }

    It 'grades owners adding guests only when the option is set' {
        $Unset = Get-CIPPBaselineM365GroupGuestSettingsState -TenantFilter $script:Tenant -Item ([PSCustomObject]@{ Variables = [PSCustomObject]@{ AllowGuestsToBeGroupOwner = $false; AllowGuestsToAccessGroups = $true } })
        $Unset.Expected.PSObject.Properties['allowToAddGuests'] | Should -BeNullOrEmpty
        $Set = Get-CIPPBaselineM365GroupGuestSettingsState -TenantFilter $script:Tenant -Item ([PSCustomObject]@{ Variables = [PSCustomObject]@{ AllowGuestsToBeGroupOwner = $false; AllowGuestsToAccessGroups = $true; AllowToAddGuests = [PSCustomObject]@{ label = 'Block'; value = 'false' } } })
        $Set.Expected.allowToAddGuests | Should -Be 'false'
        $Set.Current.allowToAddGuests | Should -Be 'true'
    }

    It 'overrides AllowToAddGuests only when configured and resends every other value' {
        $script:Live = @{ id = 'setting-id'; displayName = 'Group.Unified'; values = @(
                @{ name = 'AllowGuestsToBeGroupOwner'; value = 'false' },
                @{ name = 'AllowToAddGuests'; value = 'true' },
                @{ name = 'EnableGroupCreation'; value = 'false' }
            ) } | ConvertTo-Cached
        Mock New-GraphGetRequest { @($script:Live) }
        $script:Posts = [System.Collections.Generic.List[object]]::new()
        Mock New-GraphPostRequest { $script:Posts.Add($body) }
        Invoke-CIPPBaselineM365GroupGuestSettings -TenantFilter $script:Tenant -Current $null -Remediate ([PSCustomObject]@{ allowGuestsToBeGroupOwner = $false; allowGuestsToAccessGroups = $true; allowToAddGuests = 'false' })
        Invoke-CIPPBaselineM365GroupGuestSettings -TenantFilter $script:Tenant -Current $null -Remediate ([PSCustomObject]@{ allowGuestsToBeGroupOwner = $false; allowGuestsToAccessGroups = $true })
        $Blocked = @{}; foreach ($V in ($script:Posts[0] | ConvertFrom-Json).values) { $Blocked[$V.name] = $V.value }
        $Unset = @{}; foreach ($V in ($script:Posts[1] | ConvertFrom-Json).values) { $Unset[$V.name] = $V.value }
        $Blocked['AllowToAddGuests'] | Should -Be 'false'
        $Blocked['EnableGroupCreation'] | Should -Be 'false'
        $Unset['AllowToAddGuests'] | Should -Be 'true'
    }

    It 'grades sensitivity labels for groups and sites only when set, and needs Entra P1 and a label plan only when On' {
        $Base = @{ AllowGuestsToBeGroupOwner = $false; AllowGuestsToAccessGroups = $true }
        $Unset = Get-CIPPBaselineM365GroupGuestSettingsState -TenantFilter $script:Tenant -Item ([PSCustomObject]@{ Variables = [PSCustomObject]$Base })
        $Unset.Expected.PSObject.Properties['enableMIPLabels'] | Should -BeNullOrEmpty
        $Unset.RequiredCapabilities | Should -BeNullOrEmpty

        $Off = Get-CIPPBaselineM365GroupGuestSettingsState -TenantFilter $script:Tenant -Item ([PSCustomObject]@{ Variables = [PSCustomObject]($Base + @{ EnableMIPLabels = 'false' }) })
        $Off.Expected.enableMIPLabels | Should -Be 'false'
        $Off.Current.enableMIPLabels | Should -Be ''
        $Off.RequiredCapabilities | Should -BeNullOrEmpty

        $On = Get-CIPPBaselineM365GroupGuestSettingsState -TenantFilter $script:Tenant -Item ([PSCustomObject]@{ Variables = [PSCustomObject]($Base + @{ EnableMIPLabels = [PSCustomObject]@{ label = 'On'; value = 'true' } }) })
        $On.Expected.enableMIPLabels | Should -Be 'true'
        @($On.RequiredCapabilities).Count | Should -Be 2
        @($On.RequiredCapabilities)[0] | Should -Be @('AAD_PREMIUM', 'AAD_PREMIUM_P2')
        @($On.RequiredCapabilities)[1] | Should -Contain 'MIP_S_CLP1'
    }
}

Describe 'EntitlementManagementExternalUsers' {
    It 'grades and writes the action and the ISO duration built from the days, licence-gated' {
        $Definition = Get-Content (Join-Path $script:Definitions 'Entra (AAD) Standards/EntitlementManagementExternalUsers.json') -Raw | ConvertFrom-Json
        $Definition.read.cacheType | Should -Be 'EntitlementManagementSettings'
        $Definition.remediate.requests[0].uri | Should -Be 'identityGovernance/entitlementManagement/settings'
        $Definition.remediate.requests[0].body.externalUserLifecycleAction | Should -Be '%lifecycleAction%'
        $Definition.remediate.requests[0].body.durationUntilExternalUserDeletedAfterBlocked | Should -Be 'P%deleteAfterDays%D'
        $Definition.variables.lifecycleAction.required | Should -BeTrue
        $Definition.variables.deleteAfterDays.default | Should -Be 30
        @($Definition.requiredCapabilities) | Should -Be @('AAD_PREMIUM_P2', 'Entra_Identity_Governance')
    }
}

Describe 'Get-CIPPBaselineEntitlementManagementExternalUsersState' {
    BeforeAll {
        . (Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public/PrepareHooks/Get-CIPPBaselineEntitlementManagementExternalUsersState.ps1')
        function Invoke-Hook { param($Variables) Get-CIPPBaselineEntitlementManagementExternalUsersState -TenantFilter $script:Tenant -Item ([PSCustomObject]@{ Variables = [PSCustomObject]$Variables }) }
    }
    BeforeEach { Mock Get-CIPPBaselineCacheRows { @([PSCustomObject]@{ id = 'singleton'; externalUserLifecycleAction = 'blockSignIn'; durationUntilExternalUserDeletedAfterBlocked = 'P30D' }) } }

    It 'grades only the action when it does not remove users, so a stored duration Graph keeps is not drift' {
        $Prepared = Invoke-Hook @{ lifecycleAction = 'blockSignIn'; deleteAfterDays = 14 }
        @($Prepared.Expected.PSObject.Properties.Name) | Should -Be @('externalUserLifecycleAction')
        $Prepared.Current.externalUserLifecycleAction | Should -Be 'blockSignIn'
    }

    It 'grades the days as an ISO duration when the action removes users' {
        $Prepared = Invoke-Hook @{ lifecycleAction = [PSCustomObject]@{ label = 'Remove'; value = 'blockSignInAndDelete' }; deleteAfterDays = '14' }
        $Prepared.Expected.externalUserLifecycleAction | Should -Be 'blockSignInAndDelete'
        $Prepared.Expected.durationUntilExternalUserDeletedAfterBlocked | Should -Be 'P14D'
        $Prepared.Current.durationUntilExternalUserDeletedAfterBlocked | Should -Be 'P30D'
    }

    It 'is No Data without a cached settings object' {
        Mock Get-CIPPBaselineCacheRows { @() }
        (Invoke-Hook @{ lifecycleAction = 'none' }).Current | Should -BeNullOrEmpty
    }
}

Describe 'Set-CIPPDBCacheEntitlementManagementSettings' {
    BeforeAll {
        function Test-CIPPStandardLicense { param($StandardName, $TenantFilter, $Preset, [switch]$SkipLog) }
        function Add-CIPPDbItem { param($TenantFilter, $Type, $Data, [switch]$AddCount, [switch]$ClearOnEmpty) }
        . (Join-Path $script:RepoRoot 'Modules/CIPPDB/Public/DBCache/Set-CIPPDBCacheEntitlementManagementSettings.ps1')
    }

    It 'records an empty collection without calling Graph on an unlicensed tenant' {
        Mock Test-CIPPStandardLicense { $false }
        Mock New-GraphGetRequest { }
        Mock Add-CIPPDbItem { }
        Set-CIPPDBCacheEntitlementManagementSettings -TenantFilter $script:Tenant
        Should -Invoke New-GraphGetRequest -Times 0
        Should -Invoke Add-CIPPDbItem -Times 1 -Exactly -ParameterFilter { $ClearOnEmpty -and @($Data).Count -eq 0 }
    }

    It 'caches the settings app-only on a licensed tenant' {
        Mock Test-CIPPStandardLicense { $true }
        Mock New-GraphGetRequest { [PSCustomObject]@{ id = 'singleton'; externalUserLifecycleAction = 'none' } }
        Mock Add-CIPPDbItem { }
        Set-CIPPDBCacheEntitlementManagementSettings -TenantFilter $script:Tenant
        Should -Invoke New-GraphGetRequest -Times 1 -Exactly -ParameterFilter { $AsApp -eq $true -and $uri -like '*entitlementManagement/settings' }
        Should -Invoke Add-CIPPDbItem -Times 1 -Exactly -ParameterFilter { $Data[0].id -eq 'singleton' }
    }
}
