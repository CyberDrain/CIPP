# Pester tests for Get-CIPPMFAState — guest/external user CA coverage.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Get-CIPPMFAState.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Get-CIPPExternalDomainTenant.ps1')

    function New-GraphGetRequest { param($uri, $tenantid, $AsApp, $ErrorAction) }
    function New-GraphBulkRequest { param($Requests, $tenantid, $asapp, $Version) }
    function Write-LogMessage { param($headers, $API, $Tenant, $message, $Sev, $LogData) }
    function Test-CIPPStandardLicense { param($StandardName, $TenantFilter, $Preset, [switch]$SkipLog) $true }

    $script:ProvidersOff = {
        [pscustomobject]@{ id = 'Sms'; status = 200; body = [pscustomobject]@{ state = 'disabled' } }
        [pscustomobject]@{ id = 'Voice'; status = 200; body = [pscustomobject]@{ state = 'disabled' } }
    }
    $script:IsProviderBatch = { @($Requests.id) -contains 'Sms' }

    $script:TenantA = 'aaaaaaaa-0000-0000-0000-000000000001'
    $script:TenantB = 'bbbbbbbb-0000-0000-0000-000000000002'
    $script:Users = @(
        [pscustomobject]@{ id = 'u-member'; userPrincipalName = 'alice@contoso.com'; displayName = 'Alice'; accountEnabled = $true; assignedLicenses = @(); userType = 'Member' }
        [pscustomobject]@{ id = 'u-b2bguest'; userPrincipalName = 'bob_fabrikam.com#EXT#@contoso.com'; displayName = 'Bob'; accountEnabled = $true; assignedLicenses = @(); userType = 'Guest' }
        [pscustomobject]@{ id = 'u-intguest'; userPrincipalName = 'carol@contoso.com'; displayName = 'Carol'; accountEnabled = $true; assignedLicenses = @(); userType = 'Guest' }
        [pscustomobject]@{ id = 'u-extmember'; userPrincipalName = 'dave_tailspin.com#EXT#@contoso.com'; displayName = 'Dave'; accountEnabled = $true; assignedLicenses = @(); userType = 'Member' }
    )

    function New-TestPolicy {
        param ([hashtable]$Users)
        $UserBlock = @{
            includeUsers  = @()
            excludeUsers  = @()
            includeGroups = @()
            excludeGroups = @()
            includeRoles  = @()
            excludeRoles  = @()
        }
        foreach ($Key in $Users.Keys) { $UserBlock[$Key] = $Users[$Key] }
        [pscustomobject]@{
            id            = 'policy-1'
            displayName   = 'Guest MFA'
            state         = 'enabled'
            grantControls = [pscustomobject]@{ builtInControls = @('mfa') }
            conditions    = [pscustomobject]@{
                applications = [pscustomobject]@{ includeApplications = @('All') }
                users        = [pscustomobject]$UserBlock
            }
        }
    }

    function Get-TestMFAState {
        param ($Policy)
        Mock -CommandName New-GraphGetRequest -MockWith { $script:Users } -ParameterFilter { $uri -like '*/users?*' }
        Mock -CommandName New-GraphGetRequest -MockWith { [pscustomobject]@{ IsEnabled = $false } } -ParameterFilter { $uri -like '*identitySecurityDefaultsEnforcementPolicy*' }
        Mock -CommandName New-GraphGetRequest -MockWith { $script:Users | ForEach-Object { [pscustomobject]@{ userPrincipalName = $_.userPrincipalName; isMfaRegistered = $true; isMfaCapable = $true; methodsRegistered = @() } } } -ParameterFilter { $uri -like '*userRegistrationDetails*' }
        Mock -CommandName New-GraphGetRequest -MockWith { $Policy } -ParameterFilter { $uri -like '*/conditionalAccess/policies*' }
        $Rows = @(Get-CIPPMFAState -TenantFilter 'contoso.com')
        $Map = @{}
        foreach ($Row in $Rows) { $Map[$Row.ID] = $Row }
        return $Map
    }
}

Describe 'Get-CIPPMFAState guest coverage' {
    BeforeEach {
        Mock -CommandName New-GraphGetRequest -MockWith { @() }
        # fabrikam.com (Bob, B2B guest) -> tenant A; tailspin.com (Dave, #EXT# member) -> tenant B
        Mock -CommandName New-GraphBulkRequest -MockWith {
            foreach ($Request in $Requests) {
                $TenantId = switch ($Request.id) { 'fabrikam.com' { $script:TenantA } 'tailspin.com' { $script:TenantB } default { $null } }
                if ($TenantId) { [pscustomobject]@{ id = $Request.id; status = 200; body = [pscustomobject]@{ tenantId = $TenantId } } }
                else { [pscustomobject]@{ id = $Request.id; status = 404; body = $null } }
            }
        }
        Mock -CommandName New-GraphBulkRequest -MockWith $script:ProvidersOff -ParameterFilter $script:IsProviderBatch
    }

    It 'treats the legacy GuestsOrExternalUsers include token as every guest category' {
        $Result = Get-TestMFAState -Policy (New-TestPolicy -Users @{ includeUsers = @('GuestsOrExternalUsers') })

        $Result['u-b2bguest'].CoveredByCA | Should -Be 'Enforced - All Apps'
        $Result['u-intguest'].CoveredByCA | Should -Be 'Enforced - All Apps'
        $Result['u-extmember'].CoveredByCA | Should -Be 'Enforced - All Apps'
        $Result['u-member'].CoveredByCA | Should -Be 'Not Enforced'
        $Result['u-b2bguest'].CAPolicies[0].DisplayName | Should -Be 'Guest MFA'
    }

    It 'matches guestOrExternalUserTypes against the user category and trims spaces' {
        $Result = Get-TestMFAState -Policy (New-TestPolicy -Users @{
                includeGuestsOrExternalUsers = [pscustomobject]@{ guestOrExternalUserTypes = 'b2bCollaborationGuest, internalGuest'; externalTenants = [pscustomobject]@{ membershipKind = 'all' } }
            })

        $Result['u-b2bguest'].CoveredByCA | Should -Be 'Enforced - All Apps'
        $Result['u-intguest'].CoveredByCA | Should -Be 'Enforced - All Apps'
        $Result['u-extmember'].CoveredByCA | Should -Be 'Not Enforced'
        $Result['u-member'].CoveredByCA | Should -Be 'Not Enforced'
    }

    It 'covers #EXT# members when b2bCollaborationMember is targeted' {
        $Result = Get-TestMFAState -Policy (New-TestPolicy -Users @{
                includeGuestsOrExternalUsers = [pscustomobject]@{ guestOrExternalUserTypes = 'b2bCollaborationMember'; externalTenants = $null }
            })

        $Result['u-extmember'].CoveredByCA | Should -Be 'Enforced - All Apps'
        $Result['u-b2bguest'].CoveredByCA | Should -Be 'Not Enforced'
        $Result['u-intguest'].CoveredByCA | Should -Be 'Not Enforced'
    }

    It 'honours enumerated externalTenants by resolving the external UPN domain to a tenant' {
        $Result = Get-TestMFAState -Policy (New-TestPolicy -Users @{
                includeGuestsOrExternalUsers = [pscustomobject]@{
                    guestOrExternalUserTypes = 'b2bCollaborationGuest,b2bCollaborationMember'
                    externalTenants          = [pscustomobject]@{ membershipKind = 'enumerated'; members = @($script:TenantA) }
                }
            })

        $Result['u-b2bguest'].CoveredByCA | Should -Be 'Enforced - All Apps'
        $Result['u-extmember'].CoveredByCA | Should -Be 'Not Enforced'
        Should -Invoke New-GraphBulkRequest -Times 1 -Exactly -ParameterFilter {
            @($Requests.id) -contains 'fabrikam.com' -and @($Requests.id) -contains 'tailspin.com' -and @($Requests).Count -eq 2
        }
    }

    It 'only excludes guests from the enumerated tenant on an All users policy' {
        # Shape seen in real tenants: exclude the partner tenant's B2B guests from the All-users MFA policy.
        $Result = Get-TestMFAState -Policy (New-TestPolicy -Users @{
                includeUsers                 = @('All')
                excludeGuestsOrExternalUsers = [pscustomobject]@{
                    guestOrExternalUserTypes = 'b2bCollaborationGuest,serviceProvider'
                    externalTenants          = [pscustomobject]@{ membershipKind = 'enumerated'; members = @($script:TenantB) }
                }
            })

        $Result['u-b2bguest'].CoveredByCA | Should -Be 'Enforced - All Apps'
        $Result['u-extmember'].CoveredByCA | Should -Be 'Enforced - All Apps'
        $Result['u-member'].CoveredByCA | Should -Be 'Enforced - All Apps'
    }

    It 'reports Unknown instead of a verdict when the tenant lookup fails' {
        Mock -CommandName New-GraphBulkRequest -MockWith { throw 'Graph 429' }
        $Result = Get-TestMFAState -Policy (New-TestPolicy -Users @{
                includeUsers                 = @('All')
                excludeGuestsOrExternalUsers = [pscustomobject]@{ guestOrExternalUserTypes = 'b2bCollaborationGuest'; externalTenants = [pscustomobject]@{ membershipKind = 'enumerated'; members = @($script:TenantB) } }
            })

        $Result['u-b2bguest'].CoveredByCA | Should -Be 'Unknown - external tenant lookup failed'
        $Result['u-b2bguest'].CAPolicies[0].UserIncluded | Should -BeNullOrEmpty
        $Result['u-extmember'].CoveredByCA | Should -Be 'Enforced - All Apps'
        $Result['u-member'].CoveredByCA | Should -Be 'Enforced - All Apps'
    }

    It 'treats a per-domain 404 as no home tenant rather than unknown' {
        Mock -CommandName New-GraphBulkRequest -MockWith { foreach ($Request in $Requests) { [pscustomobject]@{ id = $Request.id; status = 404; body = $null } } }
        $Result = Get-TestMFAState -Policy (New-TestPolicy -Users @{
                includeUsers                 = @('All')
                excludeGuestsOrExternalUsers = [pscustomobject]@{ guestOrExternalUserTypes = 'b2bCollaborationGuest'; externalTenants = [pscustomobject]@{ membershipKind = 'enumerated'; members = @($script:TenantB) } }
            })

        $Result['u-b2bguest'].CoveredByCA | Should -Be 'Enforced - All Apps'
        $Result['u-b2bguest'].CAPolicies[0].UserIncluded | Should -BeTrue
    }

    It 'keeps a definite verdict when another policy covers the user' {
        Mock -CommandName New-GraphBulkRequest -MockWith { foreach ($Request in $Requests) { [pscustomobject]@{ id = $Request.id; status = 429; body = $null } } }
        $Policies = @(
            (New-TestPolicy -Users @{
                    includeUsers                 = @('All')
                    excludeGuestsOrExternalUsers = [pscustomobject]@{ guestOrExternalUserTypes = 'b2bCollaborationGuest'; externalTenants = [pscustomobject]@{ membershipKind = 'enumerated'; members = @($script:TenantB) } }
                })
            (New-TestPolicy -Users @{ includeUsers = @('GuestsOrExternalUsers') })
        )
        $Result = Get-TestMFAState -Policy $Policies

        $Result['u-b2bguest'].CoveredByCA | Should -Be 'Enforced - All Apps'
    }

    It 'skips the tenant lookup when no policy enumerates external tenants for a B2B type' {
        $Result = Get-TestMFAState -Policy (New-TestPolicy -Users @{
                includeUsers                 = @('All')
                excludeGuestsOrExternalUsers = [pscustomobject]@{ guestOrExternalUserTypes = 'serviceProvider'; externalTenants = [pscustomobject]@{ membershipKind = 'enumerated'; members = @($script:TenantA) } }
            })

        $Result['u-b2bguest'].CoveredByCA | Should -Be 'Enforced - All Apps'
        Should -Invoke New-GraphBulkRequest -Times 0 -Exactly -ParameterFilter { @($Requests.id) -notcontains 'Sms' }
    }

    It 'excludes guests from an All users policy via excludeGuestsOrExternalUsers' {
        $Result = Get-TestMFAState -Policy (New-TestPolicy -Users @{
                includeUsers                 = @('All')
                excludeGuestsOrExternalUsers = [pscustomobject]@{ guestOrExternalUserTypes = 'b2bCollaborationGuest'; externalTenants = [pscustomobject]@{ membershipKind = 'all' } }
            })

        $Result['u-b2bguest'].CoveredByCA | Should -Be 'Not Enforced'
        $Result['u-b2bguest'].CAPolicies[0].UserIncluded | Should -BeFalse
        $Result['u-intguest'].CoveredByCA | Should -Be 'Enforced - All Apps'
        $Result['u-member'].CoveredByCA | Should -Be 'Enforced - All Apps'
    }

    It 'honours the legacy GuestsOrExternalUsers exclude token' {
        $Result = Get-TestMFAState -Policy (New-TestPolicy -Users @{
                includeUsers = @('All')
                excludeUsers = @('GuestsOrExternalUsers')
            })

        $Result['u-b2bguest'].CoveredByCA | Should -Be 'Not Enforced'
        $Result['u-intguest'].CoveredByCA | Should -Be 'Not Enforced'
        $Result['u-extmember'].CoveredByCA | Should -Be 'Not Enforced'
        $Result['u-member'].CoveredByCA | Should -Be 'Enforced - All Apps'
    }

    It 'requests group details once when a group is both included and excluded' {
        $Policies = @(
            New-TestPolicy -Users @{ includeGroups = @('group-x') }
            New-TestPolicy -Users @{ includeUsers = @('All'); excludeGroups = @('group-x') }
        )
        $null = Get-TestMFAState -Policy $Policies

        Should -Invoke New-GraphBulkRequest -Times 1 -Exactly -ParameterFilter {
            @($Requests.id) -contains 'details-group-x' -and @($Requests.id | Select-Object -Unique).Count -eq @($Requests).Count
        }
        Should -Invoke New-GraphBulkRequest -Times 0 -Exactly -ParameterFilter {
            @($Requests.id | Select-Object -Unique).Count -ne @($Requests).Count
        }
    }
}

Describe 'Get-CIPPMFAState licensing' {
    BeforeEach {
        Mock -CommandName New-GraphGetRequest -MockWith { @() }
        Mock -CommandName New-GraphGetRequest -MockWith { $script:Users } -ParameterFilter { $uri -like '*/users?*' }
        Mock -CommandName New-GraphGetRequest -MockWith { [pscustomobject]@{ IsEnabled = $true } } -ParameterFilter { $uri -like '*identitySecurityDefaultsEnforcementPolicy*' }
        Mock -CommandName New-GraphBulkRequest -MockWith { @() }
        Mock -CommandName New-GraphBulkRequest -MockWith $script:ProvidersOff -ParameterFilter $script:IsProviderBatch
        Mock -CommandName Write-LogMessage -MockWith {}
    }

    It 'skips registration details and logs nothing on a tenant without Entra ID P1' {
        Mock -CommandName Test-CIPPStandardLicense -MockWith { $false }

        $Rows = @(Get-CIPPMFAState -TenantFilter 'contoso.com')

        $Rows.Count | Should -Be $script:Users.Count
        $Rows[0].CoveredByCA | Should -Be 'MFA registration not available - licensing required for Conditional Access reporting'
        $Rows[0].CoveredBySD | Should -BeTrue
        Should -Invoke New-GraphGetRequest -Times 0 -Exactly -ParameterFilter { $uri -like '*userRegistrationDetails*' }
        Should -Invoke Write-LogMessage -Times 0 -Exactly
    }

    It 'logs a registration failure on a licensed tenant' {
        Mock -CommandName Test-CIPPStandardLicense -MockWith { $true }
        Mock -CommandName New-GraphGetRequest -MockWith { throw "Tenant is not a B2C tenant and doesn't have premium license" } -ParameterFilter { $uri -like '*userRegistrationDetails*' }

        $null = @(Get-CIPPMFAState -TenantFilter 'contoso.com')

        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $Sev -eq 'Error' }
    }
}

Describe 'Get-CIPPMFAState SMS and voice reliance' {
    BeforeAll {
        function Get-PhoneRow {
            param ($Registrations, $Sms = @{ state = 'disabled' }, $Voice = @{ state = 'disabled' })
            $PhoneUsers = @(foreach ($Reg in $Registrations) {
                [pscustomobject]@{ id = $Reg.userPrincipalName; userPrincipalName = $Reg.userPrincipalName; displayName = $Reg.userPrincipalName; accountEnabled = $true; assignedLicenses = @(); userType = 'Member' }
                })
            $PhoneUsers += [pscustomobject]@{ id = 'noreg@contoso.com'; userPrincipalName = 'noreg@contoso.com'; displayName = 'No reg'; accountEnabled = $true; assignedLicenses = @(); userType = 'Member' }
            Mock -CommandName New-GraphGetRequest -MockWith { $PhoneUsers } -ParameterFilter { $uri -like '*/users?*' }
            Mock -CommandName New-GraphGetRequest -MockWith { foreach ($Reg in $Registrations) { [pscustomobject]$Reg } } -ParameterFilter { $uri -like '*userRegistrationDetails*' }
            Mock -CommandName New-GraphBulkRequest -ParameterFilter $script:IsProviderBatch -MockWith {
                [pscustomobject]@{ id = 'Sms'; status = 200; body = [pscustomobject]$Sms }
                [pscustomobject]@{ id = 'Voice'; status = 200; body = [pscustomobject]$Voice }
            }
            $Map = @{}
            foreach ($Row in @(Get-CIPPMFAState -TenantFilter 'contoso.com')) { $Map[$Row.UPN] = $Row }
            return $Map
        }
        function New-Reg {
            param ($Upn, [string[]]$Methods, $UserPreferred = 'none', $SystemEnabled = $false, $SystemMethods = @())
            @{ userPrincipalName = $Upn; isMfaRegistered = $true; isMfaCapable = $true; methodsRegistered = $Methods; userPreferredMethodForSecondaryAuthentication = $UserPreferred; isSystemPreferredAuthenticationMethodEnabled = $SystemEnabled; systemPreferredAuthenticationMethods = $SystemMethods }
        }
    }

    BeforeEach {
        Mock -CommandName New-GraphGetRequest -MockWith { @() }
        Mock -CommandName New-GraphBulkRequest -MockWith { @() }
        Mock -CommandName Write-LogMessage -MockWith {}
        Mock -CommandName Test-CIPPStandardLicense -MockWith { $true }
    }

    It 'classifies users by how much they rely on phone methods' {
        $Rows = Get-PhoneRow -Registrations @(
            (New-Reg 'phone@contoso.com' @('mobilePhone'))
            (New-Reg 'email@contoso.com' @('mobilePhone', 'email') 'sms')
            (New-Reg 'smsdefault@contoso.com' @('mobilePhone', 'passKeyDeviceBound', 'microsoftAuthenticatorPush') 'sms')
            (New-Reg 'push@contoso.com' @('mobilePhone', 'microsoftAuthenticatorPush') 'push')
            (New-Reg 'system@contoso.com' @('mobilePhone', 'microsoftAuthenticatorPush') 'sms' $true @('push'))
            (New-Reg 'systemsms@contoso.com' @('mobilePhone', 'microsoftAuthenticatorPush') 'push' $true @('Sms'))
        )

        $Rows['phone@contoso.com'].PhoneMFA | Should -Be 'Phone only'
        $Rows['phone@contoso.com'].DefaultMethod | Should -BeNullOrEmpty
        $Rows['email@contoso.com'].PhoneMFA | Should -Be 'Phone only'
        $Rows['smsdefault@contoso.com'].PhoneMFA | Should -Be 'Phone preferred'
        $Rows['smsdefault@contoso.com'].DefaultMethod | Should -Be 'sms'
        $Rows['push@contoso.com'].PhoneMFA | Should -Be 'Not affected'
        $Rows['system@contoso.com'].DefaultMethod | Should -Be 'push'
        $Rows['system@contoso.com'].PhoneMFA | Should -Be 'Not affected'
        $Rows['systemsms@contoso.com'].DefaultMethod | Should -Be 'Sms'
        $Rows['systemsms@contoso.com'].PhoneMFA | Should -Be 'Phone preferred'
        $Rows['noreg@contoso.com'].PhoneMFA | Should -BeNullOrEmpty
        $Rows['noreg@contoso.com'].DefaultMethod | Should -BeNullOrEmpty
    }

    It 'reports <Expected> for the tenant provider' -ForEach @(
        @{ Sms = @{ state = 'enabled'; telecomProviderSettings = $null }; Voice = @{ state = 'disabled' }; Expected = 'None' }
        @{ Sms = @{ state = 'enabled'; telecomProviderSettings = @{ url = 'https://sms.example'; isEvaluationModeEnabled = $true } }; Voice = @{ state = 'disabled' }; Expected = 'Evaluation' }
        @{ Sms = @{ state = 'enabled'; telecomProviderSettings = @{ url = 'https://sms.example'; migrationPercentage = 50 } }; Voice = @{ state = 'disabled' }; Expected = 'Partial (50%)' }
        @{ Sms = @{ state = 'enabled'; telecomProviderSettings = @{ url = 'https://sms.example'; migrationPercentage = 100 } }; Voice = @{ state = 'enabled'; telecomProviderSettings = @{ url = 'https://voice.example' } }; Expected = 'Live' }
        @{ Sms = @{ state = 'disabled' }; Voice = @{ state = 'disabled' }; Expected = 'SMS and voice off' }
        @{ Sms = @{ state = 'enabled'; telecomProviderSettings = @{ url = 'https://sms.example' } }; Voice = @{ state = 'enabled' }; Expected = 'SMS: Live, Voice: None' }
    ) {
        $Rows = Get-PhoneRow -Registrations @((New-Reg 'phone@contoso.com' @('mobilePhone'))) -Sms $Sms -Voice $Voice
        $Rows['phone@contoso.com'].SmsVoiceProvider | Should -Be $Expected
        $Rows['noreg@contoso.com'].SmsVoiceProvider | Should -Be $Expected
    }

    It 'leaves the provider empty and logs when the settings cannot be read' {
        Mock -CommandName New-GraphGetRequest -MockWith { $script:Users } -ParameterFilter { $uri -like '*/users?*' }
        Mock -CommandName New-GraphBulkRequest -MockWith { throw 'Forbidden' } -ParameterFilter $script:IsProviderBatch
        $Rows = @(Get-CIPPMFAState -TenantFilter 'contoso.com')
        $Rows.Count | Should -Be $script:Users.Count
        foreach ($Row in $Rows) { $Row.SmsVoiceProvider | Should -BeNullOrEmpty }
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $Sev -eq 'Error' }
    }

    It 'leaves the provider empty instead of reading a 403 item as off' {
        Mock -CommandName New-GraphGetRequest -MockWith { $script:Users } -ParameterFilter { $uri -like '*/users?*' }
        Mock -CommandName New-GraphBulkRequest -ParameterFilter $script:IsProviderBatch -MockWith {
            [pscustomobject]@{ id = 'Sms'; status = 200; body = [pscustomobject]@{ state = 'disabled' } }
            [pscustomobject]@{ id = 'Voice'; status = 403; body = [pscustomobject]@{ error = [pscustomobject]@{ message = 'Forbidden' } } }
        }
        $Rows = @(Get-CIPPMFAState -TenantFilter 'contoso.com')
        foreach ($Row in $Rows) { $Row.SmsVoiceProvider | Should -BeNullOrEmpty }
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $Sev -eq 'Error' -and "$LogData" -match '403' }
    }

    It 'fetches both configurations in one batch' {
        $null = Get-PhoneRow -Registrations @((New-Reg 'phone@contoso.com' @('mobilePhone')))
        Should -Invoke New-GraphBulkRequest -Times 1 -Exactly -ParameterFilter { @($Requests).Count -eq 2 -and @($Requests.id) -contains 'Voice' -and $Version -eq 'beta' }
        Should -Invoke New-GraphGetRequest -Times 0 -Exactly -ParameterFilter { $uri -like '*authenticationMethodConfigurations*' }
    }
}

Describe 'Get-CIPPMFAState MFAMethods shape' {
    BeforeAll {
        $SharpDll = Join-Path (Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))) 'Shared/CIPPSharp/bin/CIPPSharp.dll'
        Add-Type -Path $SharpDll -ErrorAction SilentlyContinue
    }

    BeforeEach {
        Mock -CommandName New-GraphGetRequest -MockWith { @() }
        Mock -CommandName New-GraphBulkRequest -MockWith { @() }
        Mock -CommandName New-GraphBulkRequest -MockWith $script:ProvidersOff -ParameterFilter $script:IsProviderBatch
        Mock -CommandName Write-LogMessage -MockWith {}
        Mock -CommandName Test-CIPPStandardLicense -MockWith { $true }
        Mock -CommandName New-GraphGetRequest -MockWith { $script:Users[0] } -ParameterFilter { $uri -like '*/users?*' }
    }

    It 'stores <Methods.Count> registered method(s) as a JSON array' -ForEach @(
        @{ Methods = @('mobilePhone'); Json = '["mobilePhone"]' }
        @{ Methods = @('mobilePhone', 'microsoftAuthenticatorPush'); Json = '["mobilePhone","microsoftAuthenticatorPush"]' }
        @{ Methods = @(); Json = '[]' }
    ) {
        Mock -CommandName New-GraphGetRequest -MockWith { [pscustomobject]@{ userPrincipalName = 'alice@contoso.com'; isMfaRegistered = $true; isMfaCapable = $true; methodsRegistered = $Methods } } -ParameterFilter { $uri -like '*userRegistrationDetails*' }
        $Row = @(Get-CIPPMFAState -TenantFilter 'contoso.com')[0]

        , $Row.MFAMethods | Should -BeOfType [array]
        [CIPP.CippJson]::ToJson($Row, 100) | Should -Match ([regex]::Escape("`"MFAMethods`":$Json"))
    }

    It 'stores an empty array when the user has no registration row' {
        $Row = @(Get-CIPPMFAState -TenantFilter 'contoso.com')[0]
        [CIPP.CippJson]::ToJson($Row, 100) | Should -Match ([regex]::Escape('"MFAMethods":[]'))
    }
}
