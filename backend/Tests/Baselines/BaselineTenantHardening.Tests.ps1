# Intune enrollment, SharePoint and app management baselines added together.

BeforeAll {
    $script:RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $Baselines = Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public'
    function New-CIPPDbRequest { param($TenantFilter, $Type) }
    function Get-CIPPDbItem { param($TenantFilter, $Type, [switch]$CountsOnly) }
    function New-GraphPostRequest { param($uri, $tenantid, $type, $body, $AsApp) }
    function New-GraphGetRequest { param($uri, $tenantid, $AsApp) }
    function Write-LogMessage { param($API, $tenant, $message, $Sev, $LogData) }

    . (Join-Path $script:RepoRoot 'Modules/CIPPCore/Public/Get-CIPPIntuneCompareExclusions.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPCore/Public/Compare-CIPPIntuneObject.ps1')
    . (Join-Path $Baselines 'Helpers/Get-CIPPBaselineCommand.ps1')
    . (Join-Path $Baselines 'Helpers/Get-CIPPBaselineCacheRows.ps1')
    . (Join-Path $Baselines 'Helpers/Test-CIPPBaselineCacheCollected.ps1')
    . (Join-Path $Baselines 'PrepareHooks/Get-CIPPBaselineIntuneEnrollmentDeviceLimitState.ps1')
    . (Join-Path $Baselines 'PrepareHooks/Get-CIPPBaselineIntuneEnrollmentNotificationsState.ps1')
    . (Join-Path $Baselines 'Executors/Invoke-CIPPBaselineIntuneEnrollmentNotifications.ps1')
    . (Join-Path $Baselines 'Executors/Invoke-CIPPBaselineBlockUnrestrictedMultiTenantApps.ps1')

    $script:Tenant = 'contoso.onmicrosoft.com'
    function ConvertTo-Cached { param([Parameter(ValueFromPipeline = $true)]$InputObject) process { $InputObject | ConvertTo-Json -Depth 20 | ConvertFrom-Json } }
    function Get-Verdict {
        param($Expected, $Current)
        $Projected = [PSCustomObject]@{}
        foreach ($Key in $Expected.PSObject.Properties.Name) { $Projected | Add-Member -NotePropertyName $Key -NotePropertyValue $Current.$Key }
        @(Compare-CIPPIntuneObject -ReferenceObject $Expected -DifferenceObject $Projected | Where-Object { $_ })
    }
}

Describe 'Get-CIPPBaselineIntuneEnrollmentDeviceLimitState' {
    BeforeAll { $script:LimitItem = [PSCustomObject]@{ Variables = [PSCustomObject]@{ limit = '3' } } }

    It 'grades the default (lowest priority) device limit restriction only' {
        Mock New-CIPPDbRequest { @(
                (@{ id = 'group-limit'; deviceEnrollmentConfigurationType = 'limit'; priority = 1; limit = 3 } | ConvertTo-Cached),
                (@{ id = 'whfb'; deviceEnrollmentConfigurationType = 'windowsHelloForBusiness'; priority = 0 } | ConvertTo-Cached),
                (@{ id = 'default-limit'; deviceEnrollmentConfigurationType = 'limit'; priority = 0; limit = 5 } | ConvertTo-Cached)
            ) }
        $Prepared = Get-CIPPBaselineIntuneEnrollmentDeviceLimitState -Item $script:LimitItem -TenantFilter $script:Tenant
        $Prepared.Current.configurationId | Should -Be 'default-limit'
        (Get-Verdict -Expected $Prepared.Expected -Current $Prepared.Current).Count | Should -BeGreaterThan 0
    }

    It 'is compliant when the default limit matches' {
        Mock New-CIPPDbRequest { @(@{ id = 'default-limit'; deviceEnrollmentConfigurationType = 'limit'; priority = 0; limit = 3 } | ConvertTo-Cached) }
        $Prepared = Get-CIPPBaselineIntuneEnrollmentDeviceLimitState -Item $script:LimitItem -TenantFilter $script:Tenant
        (Get-Verdict -Expected $Prepared.Expected -Current $Prepared.Current).Count | Should -Be 0
    }

    It 'reports No Data when there is no device limit restriction' {
        Mock New-CIPPDbRequest { @(@{ id = 'whfb'; deviceEnrollmentConfigurationType = 'windowsHelloForBusiness'; priority = 0 } | ConvertTo-Cached) }
        (Get-CIPPBaselineIntuneEnrollmentDeviceLimitState -Item $script:LimitItem -TenantFilter $script:Tenant).Current | Should -BeNullOrEmpty
    }
}

Describe 'Get-CIPPBaselineIntuneEnrollmentNotificationsState' {
    BeforeAll {
        $script:NotifyItem = [PSCustomObject]@{ Variables = [PSCustomObject]@{ platforms = @(
                    [PSCustomObject]@{ label = 'Windows'; value = 'windows' },
                    [PSCustomObject]@{ label = 'iOS/iPadOS'; value = 'ios' },
                    [PSCustomObject]@{ label = 'macOS'; value = 'mac' }
                ) } }
    }
    BeforeEach { Mock Get-CIPPDbItem { [PSCustomObject]@{ RowKey = 'IntuneEnrollmentNotifications-Count'; DataCount = 1 } } }

    It 'grades each platform as assigned, unassigned or missing and carries the work for the executor' {
        Mock New-CIPPDbRequest { @(
                (@{ id = 'win-unassigned'; deviceEnrollmentConfigurationType = 'enrollmentNotificationsConfiguration'; platformType = 'windows'; assignments = @() } | ConvertTo-Cached),
                (@{ id = 'ios-assigned'; deviceEnrollmentConfigurationType = 'enrollmentNotificationsConfiguration'; platformType = 'ios'; assignments = @(@{ id = 'a' }) } | ConvertTo-Cached),
                (@{ id = 'limit'; deviceEnrollmentConfigurationType = 'limit'; platformType = 'mac'; assignments = @(@{ id = 'a' }) } | ConvertTo-Cached)
            ) }
        $Prepared = Get-CIPPBaselineIntuneEnrollmentNotificationsState -Item $script:NotifyItem -TenantFilter $script:Tenant
        $Prepared.Current.windows | Should -Be 'unassigned'
        $Prepared.Current.ios | Should -Be 'assigned'
        $Prepared.Current.mac | Should -Be 'missing'
        @($Prepared.Current.notificationIdsToAssign) | Should -Be @('win-unassigned')
        @($Prepared.Current.platformsToCreate) | Should -Be @('mac')
        (Get-Verdict -Expected $Prepared.Expected -Current $Prepared.Current).Count | Should -BeGreaterThan 0
    }

    It 'treats a platform with any assigned notification as compliant and leaves its unassigned ones alone' {
        Mock New-CIPPDbRequest { @(
                foreach ($Platform in 'windows', 'ios', 'mac') {
                    @{ id = "$Platform-assigned"; deviceEnrollmentConfigurationType = 'enrollmentNotificationsConfiguration'; platformType = $Platform; assignments = @(@{ id = 'a' }) } | ConvertTo-Cached
                    @{ id = "$Platform-unassigned"; deviceEnrollmentConfigurationType = 'enrollmentNotificationsConfiguration'; platformType = $Platform; assignments = @() } | ConvertTo-Cached
                }
            ) }
        $Prepared = Get-CIPPBaselineIntuneEnrollmentNotificationsState -Item $script:NotifyItem -TenantFilter $script:Tenant
        (Get-Verdict -Expected $Prepared.Expected -Current $Prepared.Current).Count | Should -Be 0
        @($Prepared.Current.notificationIdsToAssign).Count | Should -Be 0
    }

    It 'reports No Data when the cache was never collected' {
        Mock New-CIPPDbRequest { @() }
        Mock Get-CIPPDbItem { }
        (Get-CIPPBaselineIntuneEnrollmentNotificationsState -Item $script:NotifyItem -TenantFilter $script:Tenant).Current | Should -BeNullOrEmpty
    }
}

Describe 'Invoke-CIPPBaselineIntuneEnrollmentNotifications' {
    BeforeAll { $script:Spec = [PSCustomObject]@{ subject = 'New device'; message = 'Was this you?' } }

    It 'creates the notification, adds the message to the template Intune made, then assigns it' {
        Mock New-GraphPostRequest {
            if ($uri -match '/deviceEnrollmentConfigurations$') { return [PSCustomObject]@{ id = 'cfg-1'; notificationTemplates = @('Email_tpl-1') } }
        }
        Invoke-CIPPBaselineIntuneEnrollmentNotifications -Remediate $script:Spec -TenantFilter $script:Tenant -Current ([PSCustomObject]@{ platformsToCreate = @('mac'); notificationIdsToAssign = @() })
        Should -Invoke New-GraphPostRequest -Times 1 -Exactly -ParameterFilter { $uri -match '/deviceEnrollmentConfigurations$' -and $body -match '"platformType":"mac"' -and $body -match 'email_00000000-0000-0000-0000-000000000000' }
        Should -Invoke New-GraphPostRequest -Times 1 -Exactly -ParameterFilter { $uri -match '/notificationMessageTemplates/tpl-1/localizedNotificationMessages$' -and $body -match '"subject":"New device"' -and $body -match '"isDefault":true' }
        Should -Invoke New-GraphPostRequest -Times 1 -Exactly -ParameterFilter { $uri -match '/cfg-1/assign$' -and $body -match 'allLicensedUsersAssignmentTarget' }
        Should -Invoke New-GraphPostRequest -Times 3 -Exactly
    }

    It 'assigns an existing unassigned notification without creating anything' {
        Mock New-GraphPostRequest { }
        Invoke-CIPPBaselineIntuneEnrollmentNotifications -Remediate $script:Spec -TenantFilter $script:Tenant -Current ([PSCustomObject]@{ platformsToCreate = @(); notificationIdsToAssign = @('existing') })
        Should -Invoke New-GraphPostRequest -Times 1 -Exactly
        Should -Invoke New-GraphPostRequest -Times 1 -Exactly -ParameterFilter { $uri -match '/existing/assign$' }
    }

    It 'continues past a failed platform and throws only when every item failed' {
        Mock New-GraphPostRequest { if ($body -match '"platformType":"ios"' -or $uri -match '/bad/assign') { throw 'nope' } [PSCustomObject]@{ id = 'ok'; notificationTemplates = @('Email_t') } }
        { Invoke-CIPPBaselineIntuneEnrollmentNotifications -Remediate $script:Spec -TenantFilter $script:Tenant -Current ([PSCustomObject]@{ platformsToCreate = @('ios', 'mac'); notificationIdsToAssign = @() }) } | Should -Not -Throw
        Should -Invoke New-GraphPostRequest -ParameterFilter { $body -match '"platformType":"mac"' } -Times 1 -Exactly
        { Invoke-CIPPBaselineIntuneEnrollmentNotifications -Remediate $script:Spec -TenantFilter $script:Tenant -Current ([PSCustomObject]@{ platformsToCreate = @('ios'); notificationIdsToAssign = @('bad') }) } | Should -Throw
    }

    It 'removes the notification again when its message cannot be added, and does not assign it' {
        Mock New-GraphPostRequest {
            if ($uri -match '/localizedNotificationMessages$') { throw 'too long' }
            if ($uri -match '/deviceEnrollmentConfigurations$') { return [PSCustomObject]@{ id = 'cfg-1'; notificationTemplates = @('Email_tpl-1') } }
        }
        { Invoke-CIPPBaselineIntuneEnrollmentNotifications -Remediate $script:Spec -TenantFilter $script:Tenant -Current ([PSCustomObject]@{ platformsToCreate = @('mac'); notificationIdsToAssign = @() }) } | Should -Throw '*too long*'
        Should -Invoke New-GraphPostRequest -Times 1 -Exactly -ParameterFilter { $type -eq 'DELETE' -and $uri -match '/deviceEnrollmentConfigurations/cfg-1$' }
        Should -Invoke New-GraphPostRequest -Times 0 -Exactly -ParameterFilter { $uri -match '/assign$' }
    }
}

Describe 'Invoke-CIPPBaselineBlockUnrestrictedMultiTenantApps' {
    It 'writes the audience restriction without dropping the credential restrictions beside it' {
        Mock New-GraphGetRequest { [PSCustomObject]@{ applicationRestrictions = [PSCustomObject]@{
                    passwordCredentials = @([PSCustomObject]@{ restrictionType = 'passwordAddition'; state = 'enabled' })
                    redirectUris        = $null
                    audiences           = [PSCustomObject]@{ personalMicrosoftAccount = [PSCustomObject]@{ state = 'enabled' }; azureAdMultipleOrgs = $null }
                } } }
        Mock New-GraphPostRequest { }
        Invoke-CIPPBaselineBlockUnrestrictedMultiTenantApps -Remediate $null -TenantFilter $script:Tenant -Current $null
        Should -Invoke New-GraphPostRequest -Times 1 -Exactly -ParameterFilter {
            $Sent = $body | ConvertFrom-Json
            $type -eq 'PATCH' -and $Sent.isEnabled -eq $true -and $Sent.applicationRestrictions.audiences.azureAdMultipleOrgs.state -eq 'enabled' -and
            $Sent.applicationRestrictions.audiences.personalMicrosoftAccount.state -eq 'enabled' -and
            $Sent.applicationRestrictions.passwordCredentials[0].restrictionType -eq 'passwordAddition' -and
            $null -eq $Sent.applicationRestrictions.PSObject.Properties['redirectUris']
        }
    }

    It 'grades a disabled default policy as drift even when the audience restriction is on' {
        $Expected = (Get-Content -Raw (Join-Path $script:RepoRoot 'Config/BaselineStandards/Entra (AAD) Standards/BlockUnrestrictedMultiTenantApps.json') | ConvertFrom-Json).expected
        $Audience = @{ audiences = @{ azureAdMultipleOrgs = @{ state = 'enabled' } } }
        Get-Verdict -Expected $Expected -Current (@{ isEnabled = $false; applicationRestrictions = $Audience } | ConvertTo-Cached) | Should -Not -BeNullOrEmpty
        Get-Verdict -Expected $Expected -Current (@{ isEnabled = $true; applicationRestrictions = $Audience } | ConvertTo-Cached) | Should -BeNullOrEmpty
    }
}
