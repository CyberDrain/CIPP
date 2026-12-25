# Every baseline that writes Group.Unified goes through one helper: it must resend every live value with
# only the given names changed, create the object when missing, and hold a per-tenant mutex that is
# always released, so two baselines writing at once cannot undo each other.

BeforeAll {
    $script:RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $Baselines = Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public'
    function New-GraphGetRequest { param($uri, $tenantid, $AsApp) }
    function New-GraphPostRequest { param($uri, $tenantid, $type, $body, $AsApp) }
    function New-ExoRequest { [CmdletBinding()] param($tenantid, $cmdlet, $cmdParams, [switch]$Compliance) }
    function New-CIPPGroup { param($GroupObject, $TenantFilter, $APIName) }
    function Write-LogMessage { param($API, $tenant, $message, $Sev) }
    . (Join-Path $Baselines 'Helpers/Set-CIPPBaselineGroupUnifiedSetting.ps1')
    . (Join-Path $Baselines 'Executors/Invoke-CIPPBaselineDisableM365GroupUsers.ps1')
    . (Join-Path $Baselines 'Executors/Invoke-CIPPBaselineM365GroupGuestSettings.ps1')

    $script:Tenant = 'contoso.onmicrosoft.com'
    function New-Live {
        @([PSCustomObject]@{ id = 'gu-1'; displayName = 'Group.Unified'; values = @(
                    [PSCustomObject]@{ name = 'EnableGroupCreation'; value = 'true' }
                    [PSCustomObject]@{ name = 'AllowToAddGuests'; value = 'False' }
                    [PSCustomObject]@{ name = 'EnableMIPLabels'; value = 'false' }
                    [PSCustomObject]@{ name = 'GroupCreationAllowedGroupId'; value = 'old-group' }
                ) },
            [PSCustomObject]@{ id = 'pw-1'; displayName = 'Password Rule Settings'; values = @() })
    }
    # A read of settings/gu-1 returns the last PATCH, as Graph does once the write has replicated.
    function Get-ReadBack {
        [PSCustomObject]@{ id = 'gu-1'; values = @(foreach ($Entry in ($script:Patch | ConvertFrom-Json).values) { [PSCustomObject]@{ name = $Entry.name; value = $Entry.value } }) }
    }
    function Get-PatchedValues {
        $Values = @{}
        foreach ($Entry in ($script:Patch | ConvertFrom-Json).values) { $Values[$Entry.name] = $Entry.value }
        $Values
    }
    function Test-MutexFree {
        $Name = "CIPP-GroupUnified-$($script:Tenant)"
        Start-ThreadJob -ArgumentList $Name -ScriptBlock {
            param($Name)
            $Mutex = [System.Threading.Mutex]::new($false, $Name)
            $Free = $Mutex.WaitOne(0)
            if ($Free) { $Mutex.ReleaseMutex() }
            $Mutex.Dispose()
            $Free
        } | Receive-Job -Wait -AutoRemoveJob
    }
}

Describe 'Set-CIPPBaselineGroupUnifiedSetting' {
    BeforeEach {
        $script:Patch = $null
        Mock New-GraphPostRequest { if ($type -eq 'PATCH') { $script:Patch = $body } }
        Mock Start-Sleep { }
        Mock Write-LogMessage { }
        # An open handle keeps the named mutex alive between calls, so an unreleased one stays owned.
        $script:Holder = [System.Threading.Mutex]::new($false, "CIPP-GroupUnified-$($script:Tenant)")
    }
    AfterEach { $script:Holder.Dispose() }

    It 'resends every live value and overrides only the given names' {
        Mock New-GraphGetRequest { if ($uri -match '/settings/gu-1$') { return Get-ReadBack } New-Live }
        Set-CIPPBaselineGroupUnifiedSetting -TenantFilter $script:Tenant -Values @{ EnableMIPLabels = 'true' }
        Should -Invoke New-GraphPostRequest -Times 1 -Exactly -ParameterFilter { $uri -match '/settings/gu-1$' -and $type -eq 'PATCH' -and $AsApp }
        $Values = Get-PatchedValues
        $Values.Count | Should -Be 4
        $Values.EnableMIPLabels | Should -BeExactly 'true'
        $Values.AllowToAddGuests | Should -BeExactly 'False'
        $Values.EnableGroupCreation | Should -BeExactly 'true'
        $Values.GroupCreationAllowedGroupId | Should -Be 'old-group'
    }

    It 'never adds a name the live object does not carry' {
        Mock New-GraphGetRequest { if ($uri -match '/settings/gu-1$') { return Get-ReadBack } New-Live }
        Set-CIPPBaselineGroupUnifiedSetting -TenantFilter $script:Tenant -Values @{ NotASetting = 'x' }
        (Get-PatchedValues).ContainsKey('NotASetting') | Should -BeFalse
    }

    It 'creates Group.Unified from the template, then writes the overrides onto it' {
        Mock New-GraphGetRequest {
            if ($uri -match 'directorySettingTemplates/62375ab9-6b52-47ed-826b-58e47e0e304b$') {
                return [PSCustomObject]@{ values = @([PSCustomObject]@{ name = 'EnableGroupCreation'; defaultValue = 'true' }, [PSCustomObject]@{ name = 'EnableMIPLabels'; defaultValue = 'false' }) }
            }
            @()
        }
        Mock New-GraphPostRequest {
            if ($type -eq 'POST') { return [PSCustomObject]@{ id = 'new-id'; values = ($body | ConvertFrom-Json).values } }
            $script:Patch = $body
        }
        Set-CIPPBaselineGroupUnifiedSetting -TenantFilter $script:Tenant -Values @{ EnableGroupCreation = 'false' }
        Should -Invoke New-GraphPostRequest -Times 1 -Exactly -ParameterFilter {
            $Body = $body | ConvertFrom-Json
            $type -eq 'POST' -and $uri -match '/settings$' -and $AsApp -and $Body.templateId -eq '62375ab9-6b52-47ed-826b-58e47e0e304b' -and @($Body.values).Count -eq 2
        }
        Should -Invoke New-GraphPostRequest -Times 1 -Exactly -ParameterFilter { $type -eq 'PATCH' -and $uri -match '/settings/new-id$' }
        (Get-PatchedValues).EnableGroupCreation | Should -BeExactly 'false'
        (Get-PatchedValues).EnableMIPLabels | Should -BeExactly 'false'
    }

    It 'releases the tenant mutex when the write fails' {
        Mock New-GraphGetRequest { if ($uri -match '/settings/gu-1$') { return Get-ReadBack } New-Live }
        Mock New-GraphPostRequest { throw 'Graph said no' }
        { Set-CIPPBaselineGroupUnifiedSetting -TenantFilter $script:Tenant -Values @{ EnableMIPLabels = 'true' } } | Should -Throw '*Graph said no*'
        Test-MutexFree | Should -BeTrue
    }

    It 'releases the tenant mutex after a successful write' {
        Mock New-GraphGetRequest { if ($uri -match '/settings/gu-1$') { return Get-ReadBack } New-Live }
        Set-CIPPBaselineGroupUnifiedSetting -TenantFilter $script:Tenant -Values @{ EnableMIPLabels = 'true' }
        Test-MutexFree | Should -BeTrue
    }

    It 'takes over a mutex its previous holder abandoned' {
        if (-not ('CippTestMutexAbandoner' -as [type])) {
            Add-Type -TypeDefinition @'
public static class CippTestMutexAbandoner {
    public static void Abandon(string name) {
        var thread = new System.Threading.Thread(() => { new System.Threading.Mutex(false, name).WaitOne(); });
        thread.Start();
        thread.Join();
    }
}
'@
        }
        [CippTestMutexAbandoner]::Abandon("CIPP-GroupUnified-$($script:Tenant)")
        Mock New-GraphGetRequest { if ($uri -match '/settings/gu-1$') { return Get-ReadBack } New-Live }
        Set-CIPPBaselineGroupUnifiedSetting -TenantFilter $script:Tenant -Values @{ EnableMIPLabels = 'true' }
        (Get-PatchedValues).EnableMIPLabels | Should -BeExactly 'true'
        Test-MutexFree | Should -BeTrue
    }

    It 'holds the lock until the write reads back' {
        $script:Reads = 0
        $script:HeldDuringRead = [System.Collections.Generic.List[bool]]::new()
        Mock New-GraphGetRequest {
            if ($uri -notmatch '/settings/gu-1$') { return New-Live }
            $script:Reads++
            $script:HeldDuringRead.Add(-not (Test-MutexFree))
            if ($script:Reads -lt 3) { return (New-Live)[0] }
            Get-ReadBack
        }
        Set-CIPPBaselineGroupUnifiedSetting -TenantFilter $script:Tenant -Values @{ EnableMIPLabels = 'true' }
        $script:Reads | Should -Be 3
        $script:HeldDuringRead | Should -Not -Contain $false
        Should -Invoke Write-LogMessage -Times 0 -Exactly
        Test-MutexFree | Should -BeTrue
    }

    It 'gives up after a minute of stale reads with a warning instead of failing' {
        Mock New-GraphGetRequest { if ($uri -match '/settings/gu-1$') { return (New-Live)[0] } New-Live }
        { Set-CIPPBaselineGroupUnifiedSetting -TenantFilter $script:Tenant -Values @{ EnableMIPLabels = 'true' } } | Should -Not -Throw
        Should -Invoke New-GraphGetRequest -Times 12 -Exactly -ParameterFilter { $uri -match '/settings/gu-1$' }
        Should -Invoke Start-Sleep -Times 12 -Exactly
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $Sev -eq 'Warning' }
        Test-MutexFree | Should -BeTrue
    }

    It 'retries the write once when the object briefly reads as missing' {
        $script:Patches = 0
        Mock New-GraphGetRequest { if ($uri -match '/settings/gu-1$') { return Get-ReadBack } New-Live }
        Mock New-GraphPostRequest {
            $script:Patches++
            if ($script:Patches -eq 1) { throw "Resource '{0}' does not exist or one of its queried reference-property objects are not present." }
            $script:Patch = $body
        }
        Set-CIPPBaselineGroupUnifiedSetting -TenantFilter $script:Tenant -Values @{ EnableMIPLabels = 'true' }
        $script:Patches | Should -Be 2
        (Get-PatchedValues).EnableMIPLabels | Should -BeExactly 'true'
    }

    It 'retries only once' {
        Mock New-GraphGetRequest { New-Live }
        Mock New-GraphPostRequest { throw "Resource '{0}' does not exist or one of its queried reference-property objects are not present." }
        { Set-CIPPBaselineGroupUnifiedSetting -TenantFilter $script:Tenant -Values @{ EnableMIPLabels = 'true' } } | Should -Throw '*does not exist*'
        Should -Invoke New-GraphPostRequest -Times 2 -Exactly
        Test-MutexFree | Should -BeTrue
    }

    It 'keys the mutex on the tenant case-insensitively' {
        Mock New-GraphGetRequest { if ($uri -match '/settings/gu-1$') { return Get-ReadBack } New-Live }
        Set-CIPPBaselineGroupUnifiedSetting -TenantFilter 'CONTOSO.onmicrosoft.com' -Values @{ EnableMIPLabels = 'true' }
        Test-MutexFree | Should -BeTrue
    }
}

Describe 'Group.Unified executors write through the shared helper' {
    BeforeEach {
        Mock Set-CIPPBaselineGroupUnifiedSetting { }
        Mock New-ExoRequest { }
    }

    It 'DisableM365GroupUsers turns group creation off and sets the exempt group' {
        Invoke-CIPPBaselineDisableM365GroupUsers -TenantFilter $script:Tenant -Remediate ([PSCustomObject]@{ allowedGroupName = 'Group Creators' }) -Current ([PSCustomObject]@{ resolvedGroupId = 'grp-1' })
        Should -Invoke Set-CIPPBaselineGroupUnifiedSetting -Times 1 -Exactly -ParameterFilter {
            $TenantFilter -eq $script:Tenant -and $Values.Count -eq 2 -and $Values.EnableGroupCreation -eq 'false' -and $Values.GroupCreationAllowedGroupId -eq 'grp-1'
        }
    }

    It 'DisableM365GroupUsers leaves the exempt group alone when none is configured' {
        Invoke-CIPPBaselineDisableM365GroupUsers -TenantFilter $script:Tenant -Remediate ([PSCustomObject]@{}) -Current ([PSCustomObject]@{})
        Should -Invoke Set-CIPPBaselineGroupUnifiedSetting -Times 1 -Exactly -ParameterFilter { $Values.Count -eq 1 -and $Values.EnableGroupCreation -eq 'false' }
    }

    It 'M365GroupGuestSettings writes the guest values and the optional ones only when set' {
        Invoke-CIPPBaselineM365GroupGuestSettings -TenantFilter $script:Tenant -Current $null -Remediate ([PSCustomObject]@{ allowGuestsToBeGroupOwner = $false; allowGuestsToAccessGroups = 'True' })
        Should -Invoke Set-CIPPBaselineGroupUnifiedSetting -Times 1 -Exactly -ParameterFilter {
            $Values.Count -eq 2 -and $Values.AllowGuestsToBeGroupOwner -eq 'false' -and $Values.AllowGuestsToAccessGroups -eq 'true'
        }
        Should -Invoke New-ExoRequest -Times 0 -Exactly
    }

    It 'M365GroupGuestSettings syncs labels only when it turns sensitivity labels on' {
        $Spec = [PSCustomObject]@{ allowGuestsToBeGroupOwner = $false; allowGuestsToAccessGroups = $true; allowToAddGuests = 'false'; enableMIPLabels = [PSCustomObject]@{ label = 'On'; value = 'true' } }
        Invoke-CIPPBaselineM365GroupGuestSettings -TenantFilter $script:Tenant -Remediate $Spec -Current ([PSCustomObject]@{ enableMIPLabels = 'false' })
        Should -Invoke Set-CIPPBaselineGroupUnifiedSetting -Times 1 -Exactly -ParameterFilter { $Values.Count -eq 4 -and $Values.EnableMIPLabels -eq 'true' -and $Values.AllowToAddGuests -eq 'false' }
        Should -Invoke New-ExoRequest -Times 1 -Exactly -ParameterFilter { $cmdlet -eq 'Execute-AzureAdLabelSync' -and $Compliance }

        Invoke-CIPPBaselineM365GroupGuestSettings -TenantFilter $script:Tenant -Remediate $Spec -Current ([PSCustomObject]@{ enableMIPLabels = 'true' })
        Should -Invoke New-ExoRequest -Times 1 -Exactly
    }

    It 'M365GroupGuestSettings reports a failed label sync after the setting was written' {
        Mock New-ExoRequest { throw 'sync broke' }
        { Invoke-CIPPBaselineM365GroupGuestSettings -TenantFilter $script:Tenant -Remediate ([PSCustomObject]@{ allowGuestsToBeGroupOwner = $false; allowGuestsToAccessGroups = $true; enableMIPLabels = 'true' }) -Current ([PSCustomObject]@{ enableMIPLabels = '' }) } | Should -Throw '*syncing the labels*sync broke*'
        Should -Invoke Set-CIPPBaselineGroupUnifiedSetting -Times 1 -Exactly
    }
}
