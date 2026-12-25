# The on-demand MFASignInMethods lookup: a manual MFA report sync on a tenant without Entra ID P1 gets registration
# data from two calls per user, at most once every 7 days, split into parts of about five minutes that run one after
# another, and merged into the MFA report.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    function Test-CIPPStandardLicense { param($StandardName, $TenantFilter, $Preset, [switch]$SkipLog) }
    function New-GraphGetRequest { param($uri, $tenantid) }
    function New-GraphBulkRequest { param($Requests, $tenantid, $Version) }
    function Add-CIPPDbItem { param($TenantFilter, $Type, $Data, $RunId, [switch]$Append, [switch]$AddCount, [switch]$ClearOnEmpty) }
    function Get-CIPPDbItem { param($TenantFilter, $Type, [switch]$CountsOnly) }
    function Get-CIPPMFAState { param($TenantFilter) }
    function Start-CIPPOrchestrator { param($InputObject) }
    function Update-CippQueueEntry { param($RowKey, $TotalTasks, [switch]$IncrementTotalTasks) }
    function Write-LogMessage { param($API, $tenant, $message, $sev, $LogData) }
    function Get-CippException { param($Exception) }

    . (Join-Path $RepoRoot 'Modules/CIPPDB/Public/DBCache/Set-CIPPDBCacheMFASignInMethods.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPDB/Public/DBCache/Set-CIPPDBCacheMFAState.ps1')
    . (Get-ChildItem -Path (Join-Path $RepoRoot 'Modules/CIPPActivityTriggers') -Recurse -Filter 'Push-DBCacheMFASignInMethods.ps1' | Select-Object -First 1 -ExpandProperty FullName)
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Get-CIPPMFASignInMethodIndex.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Get-CIPPMFASignInMethodStatus.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Get-CIPPMFAStateReport.ps1')
}

Describe 'Set-CIPPDBCacheMFASignInMethods' {
    BeforeEach {
        Mock Write-LogMessage {}
        Mock Update-CippQueueEntry {}
        Mock Test-CIPPStandardLicense { $false }
        Mock Get-CIPPDbItem { [pscustomobject]@{ PartitionKey = 'contoso.com'; Timestamp = [DateTimeOffset]::UtcNow.AddDays(-8) } }
        Mock New-GraphGetRequest { 1..451 | ForEach-Object { [pscustomobject]@{ id = "u$_" } } }
        $script:Run = $null
        Mock Start-CIPPOrchestrator { $script:Run = $InputObject; 'instance-1' }
    }

    It 'splits users into sequential parts of 225 with the first part marked' {
        Set-CIPPDBCacheMFASignInMethods -TenantFilter 'contoso.com' -QueueId 'q1'

        $script:Run.Sequential | Should -BeTrue
        $script:Run.AllowCollision | Should -BeFalse
        $script:Run.OrchestratorName | Should -Be 'MFASignInMethods_contoso.com'
        @($script:Run.Batch).Count | Should -Be 3
        @($script:Run.Batch[0].UserIds).Count | Should -Be 225
        @($script:Run.Batch[2].UserIds) | Should -Be @('u451')
        @($script:Run.Batch.First) | Should -Be @($true, $false, $false)
        @($script:Run.Batch.ScanId | Select-Object -Unique).Count | Should -Be 1
        $script:Run.Batch[0].FunctionName | Should -Be 'DBCacheMFASignInMethods'
        Should -Invoke Update-CippQueueEntry -Times 1 -Exactly -ParameterFilter { $TotalTasks -eq 3 }
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $message -eq 'MFA methods lookup started for 451 enabled users in 3 parts, roughly 11 minutes' }
    }

    It 'skips a tenant looked up in the last 7 days' {
        Mock Get-CIPPDbItem { [pscustomobject]@{ PartitionKey = 'contoso.com'; Timestamp = [DateTimeOffset]::UtcNow.AddDays(-2) } }

        Set-CIPPDBCacheMFASignInMethods -TenantFilter 'contoso.com' -QueueId 'q1'

        Should -Invoke Start-CIPPOrchestrator -Times 0 -Exactly
        Should -Invoke Update-CippQueueEntry -Times 0 -Exactly
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Info' -and $message -like 'MFA methods lookup skipped: MFA methods were looked up on * and can be looked up again after *' }
    }

    It 'leaves the sync tracker alone when a lookup is already running' {
        Mock Start-CIPPOrchestrator { 'Craft-MFASignInMethods_contoso.com-Skipped' }

        Set-CIPPDBCacheMFASignInMethods -TenantFilter 'contoso.com' -QueueId 'q1'

        Should -Invoke Update-CippQueueEntry -Times 0 -Exactly
    }

    It 'is started by a manual MFA sync and not by the nightly one' {
        Mock Get-CIPPMFAState {}
        Mock Add-CIPPDbItem {}
        Mock Set-CIPPDBCacheMFASignInMethods {}

        Set-CIPPDBCacheMFAState -TenantFilter 'contoso.com' -QueueId 'q1'
        Should -Invoke Set-CIPPDBCacheMFASignInMethods -Times 0 -Exactly

        Set-CIPPDBCacheMFAState -TenantFilter 'contoso.com' -QueueId 'q1' -OnDemand
        Should -Invoke Set-CIPPDBCacheMFASignInMethods -Times 1 -Exactly -ParameterFilter { $TenantFilter -eq 'contoso.com' -and $QueueId -eq 'q1' }
    }

    It 'does nothing on a tenant with Entra ID P1' {
        Mock Test-CIPPStandardLicense { $true }

        Set-CIPPDBCacheMFASignInMethods -TenantFilter 'contoso.com'

        Should -Invoke New-GraphGetRequest -Times 0 -Exactly
        Should -Invoke Start-CIPPOrchestrator -Times 0 -Exactly
    }
}

Describe 'Get-CIPPMFASignInMethodStatus' {
    BeforeEach {
        Mock Test-CIPPStandardLicense { $false }
        Mock Get-CIPPDbItem {} -ParameterFilter { $Type -eq 'MFASignInMethods' }
        Mock Get-CIPPDbItem { [pscustomobject]@{ DataCount = 152 } } -ParameterFilter { $Type -eq 'MFAState' }
    }

    It 'is due with a size and time estimate when the tenant has never been looked up' {
        $Status = Get-CIPPMFASignInMethodStatus -TenantFilter 'contoso.com'

        $Status.Due | Should -BeTrue
        $Status.Message | Should -Be "The tenant has no Entra ID P1, so each user's MFA methods are also looked up (about 152 users, roughly 4 minutes)."
    }

    It 'uses singular words for one user and one minute' {
        Mock Get-CIPPDbItem { [pscustomobject]@{ DataCount = 1 } } -ParameterFilter { $Type -eq 'MFAState' }

        (Get-CIPPMFASignInMethodStatus -TenantFilter 'contoso.com').Message | Should -BeLike '*(about 1 user, roughly 1 minute).'
    }

    It 'leaves the estimate out when the MFA report has no user count yet' {
        Mock Get-CIPPDbItem {} -ParameterFilter { $Type -eq 'MFAState' }

        (Get-CIPPMFASignInMethodStatus -TenantFilter 'contoso.com').Message | Should -Be "The tenant has no Entra ID P1, so each user's MFA methods are also looked up."
    }

    It 'is due again once the last lookup is more than 7 days old' {
        Mock Get-CIPPDbItem { [pscustomobject]@{ Timestamp = [DateTimeOffset]::UtcNow.AddDays(-7.1) } } -ParameterFilter { $Type -eq 'MFASignInMethods' }

        (Get-CIPPMFASignInMethodStatus -TenantFilter 'contoso.com').Due | Should -BeTrue
    }

    It 'says when the next lookup can run after a recent one' {
        Mock Get-CIPPDbItem { [pscustomobject]@{ Timestamp = [DateTimeOffset]'2099-01-01T10:00:00Z' } } -ParameterFilter { $Type -eq 'MFASignInMethods' }

        $Status = Get-CIPPMFASignInMethodStatus -TenantFilter 'contoso.com'

        $Status.Due | Should -BeFalse
        $Status.Message | Should -Be 'MFA methods were looked up on 2099-01-01 10:00 UTC and can be looked up again after 2099-01-08 10:00 UTC.'
    }

    It 'is never due on a tenant with Entra ID P1' {
        Mock Test-CIPPStandardLicense { $true }

        $Status = Get-CIPPMFASignInMethodStatus -TenantFilter 'contoso.com'

        $Status.Due | Should -BeFalse
        $Status.Message | Should -Be 'MFA methods come from the Entra ID P1 registration report.'
        Should -Invoke Get-CIPPDbItem -Times 0 -Exactly
    }
}

Describe 'Push-DBCacheMFASignInMethods' {
    BeforeEach {
        Mock Write-LogMessage {}
        $script:Writes = [System.Collections.Generic.List[object]]::new()
        Mock Add-CIPPDbItem { $script:Writes.Add([pscustomobject]@{ Rows = @($Data); Append = [bool]$Append; RunId = $RunId }) }
        Mock New-GraphBulkRequest {
            $Methods = @{
                'u-auth'  = @('#microsoft.graph.passwordAuthenticationMethod', '#microsoft.graph.microsoftAuthenticatorAuthenticationMethod', '#microsoft.graph.fido2AuthenticationMethod')
                'u-sms'   = @('#microsoft.graph.passwordAuthenticationMethod', '#microsoft.graph.phoneAuthenticationMethod', '#microsoft.graph.emailAuthenticationMethod')
                'u-pref'  = @('#microsoft.graph.phoneAuthenticationMethod', '#microsoft.graph.softwareOathAuthenticationMethod')
                'u-tap'   = @('#microsoft.graph.passwordAuthenticationMethod', '#microsoft.graph.temporaryAccessPassAuthenticationMethod')
            }
            $Preferences = @{
                'u-auth' = [pscustomobject]@{ isSystemPreferredAuthenticationMethodEnabled = $true; systemPreferredAuthenticationMethod = 'Fido2'; userPreferredMethodForSecondaryAuthentication = 'push' }
                'u-sms'  = [pscustomobject]@{ isSystemPreferredAuthenticationMethodEnabled = $true; systemPreferredAuthenticationMethod = 'Sms'; userPreferredMethodForSecondaryAuthentication = 'sms' }
                'u-pref' = [pscustomobject]@{ isSystemPreferredAuthenticationMethodEnabled = $false; systemPreferredAuthenticationMethod = 'SoftwareOTP'; userPreferredMethodForSecondaryAuthentication = 'sms' }
            }
            foreach ($Request in $Requests) {
                $Kind, $Id = $Request.id.Split('|')
                if ($Kind -eq 'm') {
                    if ($Methods.ContainsKey($Id)) {
                        $Value = @(foreach ($Type in $Methods[$Id]) { [pscustomobject]@{ '@odata.type' = $Type; phoneType = 'mobile' } })
                        [pscustomobject]@{ id = $Request.id; status = 200; body = [pscustomobject]@{ value = $Value } }
                    } else { [pscustomobject]@{ id = $Request.id; status = 429; body = $null } }
                } elseif ($Preferences.ContainsKey($Id)) {
                    [pscustomobject]@{ id = $Request.id; status = 200; body = $Preferences[$Id] }
                } else { [pscustomobject]@{ id = $Request.id; status = 404; body = $null } }
            }
        }
    }

    It 'stores method types, registration, default method and phone reliance per user' {
        Push-DBCacheMFASignInMethods -Item ([pscustomobject]@{ TenantFilter = 'contoso.com'; UserIds = @('u-auth', 'u-sms', 'u-pref', 'u-tap', 'u-throttled'); ScanId = 's1'; First = $true })

        Should -Invoke New-GraphBulkRequest -Times 1 -Exactly -ParameterFilter { @($Requests).Count -eq 10 -and $Version -eq 'beta' }
        $script:Writes.Count | Should -Be 1
        $script:Writes[0].Append | Should -BeFalse
        $script:Writes[0].RunId | Should -Be 's1'
        $Rows = @{}; foreach ($Row in $script:Writes[0].Rows) { $Rows[$Row.id] = $Row }

        $Rows.Count | Should -Be 4
        $Rows['u-auth'].MFAMethods | Should -Be @('microsoftAuthenticatorPush', 'fido2SecurityKey')
        $Rows['u-auth'].MFARegistration | Should -BeTrue
        $Rows['u-auth'].DefaultMethod | Should -Be 'Fido2'
        $Rows['u-auth'].PhoneMFA | Should -Be 'Not affected'
        $Rows['u-sms'].MFAMethods | Should -Be @('mobilePhone', 'email')
        $Rows['u-sms'].PhoneMFA | Should -Be 'Phone only'
        $Rows['u-pref'].DefaultMethod | Should -Be 'sms'
        $Rows['u-pref'].PhoneMFA | Should -Be 'Phone preferred'
        $Rows['u-tap'].MFARegistration | Should -BeFalse
        $Rows['u-tap'].DefaultMethod | Should -BeNullOrEmpty
        $Rows['u-auth'].MethodsCheckedAt | Should -Not -BeNullOrEmpty
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Warning' -and $message -like '*1 of 5 users*' }
    }

    It 'appends the later parts to the same lookup' {
        Push-DBCacheMFASignInMethods -Item ([pscustomobject]@{ TenantFilter = 'contoso.com'; UserIds = @('u-auth'); ScanId = 's1'; First = $false })

        $script:Writes[0].Append | Should -BeTrue
        $script:Writes[0].RunId | Should -Be 's1'
    }
}

Describe 'Get-CIPPMFAStateReport with the on-demand lookup' {
    BeforeEach {
        Mock Write-LogMessage {}
        Mock Get-CIPPDbItem {
            [pscustomobject]@{ RowKey = 'MFAState-u1'; Timestamp = [datetime]'2026-12-25'; Data = '{"ID":"u1","DisplayName":"A","MFARegistration":null,"MFAMethods":[],"CoveredByCA":"Not Enforced - needs Entra ID P1"}' }
            [pscustomobject]@{ RowKey = 'MFAState-u2'; Timestamp = [datetime]'2026-12-25'; Data = '{"ID":"u2","DisplayName":"B","MFARegistration":null,"MFAMethods":[]}' }
            [pscustomobject]@{ RowKey = 'MFAState-u3'; Timestamp = [datetime]'2026-12-25'; Data = '{"ID":"u3","DisplayName":"C","MFARegistration":false,"MFAMethods":[]}' }
        } -ParameterFilter { $Type -eq 'MFAState' }
        Mock Get-CIPPDbItem {
            [pscustomobject]@{ RowKey = 'MFASignInMethods-Count' }
            [pscustomobject]@{ RowKey = 'MFASignInMethods-u1'; Data = '{"id":"u1","MFARegistration":true,"MFAMethods":["mobilePhone"],"DefaultMethod":"Sms","PhoneMFA":"Phone only","MethodsCheckedAt":"2026-12-25T01:00:00Z"}' }
            [pscustomobject]@{ RowKey = 'MFASignInMethods-u3'; Data = '{"id":"u3","MFARegistration":true,"MFAMethods":["fido2SecurityKey"]}' }
        } -ParameterFilter { $Type -eq 'MFASignInMethods' }
    }

    It 'fills users the registration report did not cover and leaves the rest alone' {
        $Rows = @{}; foreach ($Row in Get-CIPPMFAStateReport -TenantFilter 'contoso.com') { $Rows[$Row['ID']] = $Row }

        $Rows['u1']['MFARegistration'] | Should -BeTrue
        $Rows['u1']['MFAMethods'] | Should -Be @('mobilePhone')
        $Rows['u1']['PhoneMFA'] | Should -Be 'Phone only'
        $Rows['u1']['MethodsCheckedAt'] | Should -Not -BeNullOrEmpty
        $Rows['u2']['MFARegistration'] | Should -BeNullOrEmpty
        $Rows['u3']['MFARegistration'] | Should -BeFalse
        Should -Invoke Get-CIPPDbItem -Times 1 -Exactly -ParameterFilter { $Type -eq 'MFASignInMethods' }
    }
}
