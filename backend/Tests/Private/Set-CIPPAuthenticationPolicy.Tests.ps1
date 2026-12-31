# Pester tests for Set-CIPPAuthenticationPolicy
# Validates that method-specific sub-settings are written to the Graph PATCH body

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $FunctionPath = Join-Path $RepoRoot 'Modules/CIPPCore/Public/Set-CIPPAuthenticationPolicy.ps1'

    # Mock returns whatever the current test stored, simulating the existing Graph config
    function New-GraphGetRequest { param($Uri, $tenantid, $AsApp) return $script:mockCurrentInfo }
    function New-GraphPostRequest {
        param($tenantid, $Uri, $Type, $Body, $ContentType, $AsApp)
        $script:lastBody = $Body
        $script:lastUri = $Uri
    }
    function Write-LogMessage { param($headers, $API, $tenant, $message, $sev, $LogData) }
    function Get-CippException { param($Exception) $Exception }

    . $FunctionPath
}

Describe 'Set-CIPPAuthenticationPolicy' {
    BeforeEach {
        $script:lastBody = $null
        $script:lastUri = $null
        $script:mockCurrentInfo = $null
    }

    It 'targets an external authentication method (GUID id) to the given groups' {
        # External methods (Duo, Okta, ...) are keyed by configuration GUID, not a built-in name
        $script:mockCurrentInfo = [pscustomobject]@{
            '@odata.type' = '#microsoft.graph.externalAuthenticationMethodConfiguration'
            id            = '68801234-aaaa-bbbb-cccc-1234567896ea'
            displayName   = 'Cisco Duo'
            state         = 'enabled'
            appId         = '11111111-2222-3333-4444-555555555555'
            includeTargets = @()
        }

        $Result = Set-CIPPAuthenticationPolicy -Tenant 'contoso.onmicrosoft.com' -AuthenticationMethodId '68801234-aaaa-bbbb-cccc-1234567896ea' `
            -Enabled $true -GroupIds @('group-a', 'group-b')

        $script:lastUri | Should -BeLike '*/authenticationMethodConfigurations/68801234-aaaa-bbbb-cccc-1234567896ea'
        $body = $script:lastBody | ConvertFrom-Json
        $body.state | Should -Be 'enabled'
        $body.'@odata.type' | Should -Be '#microsoft.graph.externalAuthenticationMethodConfiguration'
        @($body.includeTargets).id | Should -Be @('group-a', 'group-b')
        $Result | Should -BeLike "*external method 'Cisco Duo'*"
    }

    It 'rejects an id that is neither a built-in method name nor a GUID' {
        { Set-CIPPAuthenticationPolicy -Tenant 'contoso.onmicrosoft.com' -AuthenticationMethodId 'NotAMethod' -Enabled $true } |
            Should -Throw -ExpectedMessage '*not a built-in authentication method name*'
        $script:lastBody | Should -BeNullOrEmpty
    }

    It 'writes Temporary Access Pass sub-settings to the PATCH body' {
        $script:mockCurrentInfo = [pscustomobject]@{
            state                    = 'disabled'
            isUsableOnce             = $true
            minimumLifetimeInMinutes = 10
            maximumLifetimeInMinutes = 20
            defaultLifetimeInMinutes = 15
            defaultLength            = 8
        }

        Set-CIPPAuthenticationPolicy -Tenant 'contoso.onmicrosoft.com' -AuthenticationMethodId 'TemporaryAccessPass' `
            -Enabled $true -TAPisUsableOnce $false -TAPDefaultLength 12 -TAPDefaultLifeTime 90

        $body = $script:lastBody | ConvertFrom-Json
        $body.state | Should -Be 'enabled'
        $body.isUsableOnce | Should -Be $false
        $body.defaultLength | Should -Be 12
        $body.defaultLifetimeInMinutes | Should -Be 90
    }

    It 'honors the FIDO2 attestation/self-service parameters instead of forcing true' {
        $script:mockCurrentInfo = [pscustomobject]@{
            state                            = 'disabled'
            isAttestationEnforced            = $true
            isSelfServiceRegistrationAllowed = $true
        }

        Set-CIPPAuthenticationPolicy -Tenant 'contoso.onmicrosoft.com' -AuthenticationMethodId 'FIDO2' `
            -Enabled $true -FIDO2AttestationEnforced $false -FIDO2SelfServiceRegistration $false

        $body = $script:lastBody | ConvertFrom-Json
        $body.isAttestationEnforced | Should -Be $false
        $body.isSelfServiceRegistrationAllowed | Should -Be $false
    }

    It 'defaults FIDO2 to enforced/allowed when no parameters are passed' {
        $script:mockCurrentInfo = [pscustomobject]@{
            state                            = 'disabled'
            isAttestationEnforced            = $false
            isSelfServiceRegistrationAllowed = $false
        }

        Set-CIPPAuthenticationPolicy -Tenant 'contoso.onmicrosoft.com' -AuthenticationMethodId 'FIDO2' -Enabled $true

        $body = $script:lastBody | ConvertFrom-Json
        $body.isAttestationEnforced | Should -Be $true
        $body.isSelfServiceRegistrationAllowed | Should -Be $true
    }

    It 'aligns FIDO2 attestation with the DEFAULT passkey profile when no parameter is passed' {
        # Graph rejects a top-level attestation flag that disagrees with the default
        # profile ("Attestation enforcement cannot be enabled when it is disabled in
        # default passkey profile", proven live) - the enable must align, not force.
        $script:mockCurrentInfo = [pscustomobject]@{
            state                            = 'disabled'
            isAttestationEnforced            = $false
            isSelfServiceRegistrationAllowed = $true
            defaultPasskeyProfile            = 'p-default'
            passkeyProfiles                  = @(
                [pscustomobject]@{ id = 'p-other'; attestationEnforcement = 'enforced'; keyRestrictions = [pscustomobject]@{ isEnforced = $false; enforcementType = 'allow'; aaGuids = @() } }
                [pscustomobject]@{ id = 'p-default'; attestationEnforcement = 'disabled'; keyRestrictions = [pscustomobject]@{ isEnforced = $false; enforcementType = 'allow'; aaGuids = @() } }
            )
        }

        Set-CIPPAuthenticationPolicy -Tenant 'contoso.onmicrosoft.com' -AuthenticationMethodId 'FIDO2' -Enabled $true

        $body = $script:lastBody | ConvertFrom-Json
        $body.state | Should -Be 'enabled'
        $body.isAttestationEnforced | Should -Be $false
    }

    It 'gives FIDO2 passkey profiles missing keyRestrictions the neutral shape - Graph validates the whole config' {
        $script:mockCurrentInfo = [pscustomobject]@{
            state                            = 'disabled'
            isAttestationEnforced            = $false
            isSelfServiceRegistrationAllowed = $true
            defaultPasskeyProfile            = 'p-1'
            passkeyProfiles                  = @(
                [pscustomobject]@{ id = 'p-1'; attestationEnforcement = 'enforced' }
            )
        }

        Set-CIPPAuthenticationPolicy -Tenant 'contoso.onmicrosoft.com' -AuthenticationMethodId 'FIDO2' -Enabled $true

        $body = $script:lastBody | ConvertFrom-Json
        $body.isAttestationEnforced | Should -Be $true
        @($body.passkeyProfiles)[0].keyRestrictions.enforcementType | Should -Be 'block'
        @($body.passkeyProfiles)[0].keyRestrictions.isEnforced | Should -Be $false
    }

    It 'scopes the method to all users when GroupIds contains all_users' {
        $script:mockCurrentInfo = [pscustomobject]@{
            state          = 'disabled'
            includeTargets = @()
        }

        Set-CIPPAuthenticationPolicy -Tenant 'contoso.onmicrosoft.com' -AuthenticationMethodId 'softwareOath' `
            -Enabled $true -GroupIds @('all_users')

        $body = $script:lastBody | ConvertFrom-Json
        $body.includeTargets[0].targetType | Should -Be 'group'
        $body.includeTargets[0].id | Should -Be 'all_users'
    }

    It 'stamps SMS isUsableForSignIn onto every include-target' {
        $script:mockCurrentInfo = [pscustomobject]@{
            state          = 'disabled'
            includeTargets = @(
                [pscustomobject]@{ targetType = 'group'; id = 'all_users' }
            )
        }

        Set-CIPPAuthenticationPolicy -Tenant 'contoso.onmicrosoft.com' -AuthenticationMethodId 'SMS' `
            -Enabled $true -SmsIsUsableForSignIn $true

        $body = $script:lastBody | ConvertFrom-Json
        $body.includeTargets[0].isUsableForSignIn | Should -Be $true
    }

    It 'keeps SMS sign-in <Desired> on the new targets when groups are set in the same call' -ForEach @(
        @{ Desired = $true }
        @{ Desired = $false }
    ) {
        # Setting groups rebuilds the include targets, so a flag stamped before that is lost
        $script:mockCurrentInfo = [pscustomobject]@{
            state          = 'enabled'
            includeTargets = @(
                [pscustomobject]@{ targetType = 'group'; id = 'old-group'; isUsableForSignIn = (-not $Desired) }
            )
        }

        $Result = Set-CIPPAuthenticationPolicy -Tenant 'contoso.onmicrosoft.com' -AuthenticationMethodId 'SMS' `
            -Enabled $true -SmsIsUsableForSignIn $Desired -GroupIds @('group-a', 'group-b')

        $body = $script:lastBody | ConvertFrom-Json
        @($body.includeTargets).id | Should -Be @('group-a', 'group-b')
        @($body.includeTargets).isUsableForSignIn | Should -Be @($Desired, $Desired)
        $Result | Should -BeLike "*SMS sign-in set to $Desired and targeted groups set to group-a, group-b*"
    }

    It 'keeps SMS sign-in <Own> on a group that is already targeted when no value is given' -ForEach @(
        @{ Own = $true }
        @{ Own = $false }
    ) {
        # Graph turns SMS sign-in on for a target sent without the value
        $script:mockCurrentInfo = [pscustomobject]@{
            state          = 'enabled'
            includeTargets = @(
                [pscustomobject]@{ targetType = 'group'; id = 'group-a'; isUsableForSignIn = $Own }
                [pscustomobject]@{ targetType = 'group'; id = 'group-gone'; isUsableForSignIn = $true }
            )
        }

        Set-CIPPAuthenticationPolicy -Tenant 'contoso.onmicrosoft.com' -AuthenticationMethodId 'SMS' `
            -Enabled $true -GroupIds @('group-a', 'group-new')

        $body = $script:lastBody | ConvertFrom-Json
        @($body.includeTargets).id | Should -Be @('group-a', 'group-new')
        @($body.includeTargets).isUsableForSignIn | Should -Be @($Own, $false)
    }

    It 'gives a new SMS target sign-in <Expected> when all users had <AllUsers> and the method was <State>' -ForEach @(
        @{ State = 'enabled'; AllUsers = $true; Expected = $true }
        @{ State = 'enabled'; AllUsers = $false; Expected = $false }
        @{ State = 'disabled'; AllUsers = $true; Expected = $false }
    ) {
        $script:mockCurrentInfo = [pscustomobject]@{
            state          = $State
            includeTargets = @([pscustomobject]@{ targetType = 'group'; id = 'all_users'; isUsableForSignIn = $AllUsers })
        }

        Set-CIPPAuthenticationPolicy -Tenant 'contoso.onmicrosoft.com' -AuthenticationMethodId 'SMS' `
            -Enabled $true -GroupIds @('group-a')

        $body = $script:lastBody | ConvertFrom-Json
        $body.includeTargets[0].id | Should -Be 'group-a'
        $body.includeTargets[0].isUsableForSignIn | Should -Be $Expected
    }

    It 'says SMS sign-in is <Expected> for the targets it decided it for (<Case>)' -ForEach @(
        @{ Case = 'added group'; State = 'enabled'; Current = @{ 'group-a' = $true }; Groups = @('group-a', 'group-b'); Expected = 'off'; For = 'group-b' }
        @{ Case = 'group to all users'; State = 'enabled'; Current = @{ 'group-a' = $true }; Groups = @('all_users'); Expected = 'off'; For = 'all_users' }
        @{ Case = 'all users to groups'; State = 'enabled'; Current = @{ 'all_users' = $true }; Groups = @('group-a', 'group-b'); Expected = 'on'; For = 'group-a, group-b' }
        @{ Case = 'method was off'; State = 'disabled'; Current = @{ 'all_users' = $true }; Groups = @('group-a'); Expected = 'off'; For = 'group-a' }
    ) {
        $script:mockCurrentInfo = [pscustomobject]@{
            state          = $State
            includeTargets = @(foreach ($Id in $Current.Keys) { [pscustomobject]@{ targetType = 'group'; id = $Id; isUsableForSignIn = $Current[$Id] } })
        }

        $Result = Set-CIPPAuthenticationPolicy -Tenant 'contoso.onmicrosoft.com' -AuthenticationMethodId 'SMS' -Enabled $true -GroupIds $Groups

        $Result | Should -BeLike "*targeted groups set to $($Groups -join ', '), with SMS sign-in $Expected for newly added $For"
        $Sent = ($script:lastBody | ConvertFrom-Json).includeTargets.Where({ $_.id -in ($For -split ', ') })
        $Sent.isUsableForSignIn | Select-Object -Unique | Should -Be ($Expected -eq 'on')
    }

    It 'still says so when a value is given while SMS is being turned off, because that value is not used' {
        $script:mockCurrentInfo = [pscustomobject]@{ state = 'enabled'; includeTargets = @() }

        $Result = Set-CIPPAuthenticationPolicy -Tenant 'contoso.onmicrosoft.com' -AuthenticationMethodId 'SMS' -Enabled $false -GroupIds @('group-a') -SmsIsUsableForSignIn $true

        $Result | Should -BeLike '*with SMS sign-in off for newly added group-a'
        ($script:lastBody | ConvertFrom-Json).includeTargets[0].isUsableForSignIn | Should -Be $false
    }

    It 'does not mention newly added targets when <Case>' -ForEach @(
        @{ Case = 'the value was given'; Method = 'SMS'; Groups = @('group-a', 'group-b'); Extra = @{ SmsIsUsableForSignIn = $true } }
        @{ Case = 'every target was already there'; Method = 'SMS'; Groups = @('group-a'); Extra = @{} }
        @{ Case = 'the method is not SMS'; Method = 'Voice'; Groups = @('group-a', 'group-b'); Extra = @{} }
    ) {
        $script:mockCurrentInfo = [pscustomobject]@{
            state          = 'enabled'
            includeTargets = @([pscustomobject]@{ targetType = 'group'; id = 'group-a'; isUsableForSignIn = $false })
        }

        $Result = Set-CIPPAuthenticationPolicy -Tenant 'contoso.onmicrosoft.com' -AuthenticationMethodId $Method -Enabled $true -GroupIds $Groups @Extra

        $Result | Should -BeLike "*targeted groups set to $($Groups -join ', ')"
    }

    It 'keeps <Property> on a <Method> target that is already there' -ForEach @(
        @{ Method = 'FIDO2'; Property = 'allowedPasskeyProfiles'; Value = @('profile-1') }
        @{ Method = 'Voice'; Property = 'verificationMode'; Value = 'custom' }
        @{ Method = 'Email'; Property = 'isRegistrationRequired'; Value = $true }
    ) {
        $script:mockCurrentInfo = [pscustomobject]@{
            state                            = 'enabled'
            isAttestationEnforced            = $false
            isSelfServiceRegistrationAllowed = $true
            includeTargets                   = @([pscustomobject]@{ targetType = 'group'; id = 'group-a'; $Property = $Value })
        }

        Set-CIPPAuthenticationPolicy -Tenant 'contoso.onmicrosoft.com' -AuthenticationMethodId $Method `
            -Enabled $true -GroupIds @('group-a', 'group-new')

        $body = $script:lastBody | ConvertFrom-Json
        $body.includeTargets[0].$Property | Should -Be $Value
        $body.includeTargets[1].PSObject.Properties.Name | Should -Be @('targetType', 'id')
    }

    It 'keeps <Property> when groups are set in the same call' -ForEach @(
        @{ Method = 'Voice'; Property = 'isOfficePhoneAllowed'; Setting = @{ VoiceIsOfficePhoneAllowed = $false } }
        @{ Method = 'FIDO2'; Property = 'isSelfServiceRegistrationAllowed'; Setting = @{ FIDO2SelfServiceRegistration = $false } }
    ) {
        $script:mockCurrentInfo = [pscustomobject]@{
            state                 = 'enabled'
            isAttestationEnforced = $true
            $Property             = $true
            includeTargets        = @([pscustomobject]@{ targetType = 'group'; id = 'old-group' })
        }

        Set-CIPPAuthenticationPolicy -Tenant 'contoso.onmicrosoft.com' -AuthenticationMethodId $Method `
            -Enabled $true -GroupIds @('group-a') @Setting

        $body = $script:lastBody | ConvertFrom-Json
        $body.$Property | Should -Be $false
        $body.includeTargets[0].id | Should -Be 'group-a'
    }

    It 'clears Email exclude targets when an empty group list is supplied' {
        $script:mockCurrentInfo = [pscustomobject]@{
            state          = 'disabled'
            excludeTargets = @([pscustomobject]@{ targetType = 'group'; id = 'old-group' })
        }

        Set-CIPPAuthenticationPolicy -Tenant 'contoso.onmicrosoft.com' -AuthenticationMethodId 'Email' `
            -Enabled $true -EmailExcludeGroupIds @()

        $body = $script:lastBody | ConvertFrom-Json
        @($body.excludeTargets).Count | Should -Be 0
    }

    It 'writes exclude targets for methods other than Email' {
        $script:mockCurrentInfo = [pscustomobject]@{
            state          = 'disabled'
            excludeTargets = @()
        }

        Set-CIPPAuthenticationPolicy -Tenant 'contoso.onmicrosoft.com' -AuthenticationMethodId 'softwareOath' `
            -Enabled $true -ExcludeGroupIds @('admins')

        $body = $script:lastBody | ConvertFrom-Json
        $body.excludeTargets[0].id | Should -Be 'admins'
        $body.excludeTargets[0].targetType | Should -Be 'group'
    }

    It 'writes the Voice isOfficePhoneAllowed setting to the PATCH body' {
        $script:mockCurrentInfo = [pscustomobject]@{
            state               = 'disabled'
            isOfficePhoneAllowed = $false
        }

        Set-CIPPAuthenticationPolicy -Tenant 'contoso.onmicrosoft.com' -AuthenticationMethodId 'Voice' `
            -Enabled $true -VoiceIsOfficePhoneAllowed $true

        $body = $script:lastBody | ConvertFrom-Json
        $body.isOfficePhoneAllowed | Should -Be $true
    }

    It 'writes the Password change-after-secure-sign-in setting to the PATCH body' {
        $script:mockCurrentInfo = [pscustomobject]@{
            id                                   = 'Password'
            state                                = 'enabled'
            allowPasswordChangeAfterSecureSignIn = $false
        }

        Set-CIPPAuthenticationPolicy -Tenant 'contoso.onmicrosoft.com' -AuthenticationMethodId 'Password' `
            -Enabled $true -PasswordAllowChangeAfterSecureSignIn $true

        $script:lastUri | Should -BeLike '*authenticationMethodConfigurations/Password'
        $body = $script:lastBody | ConvertFrom-Json
        $body.allowPasswordChangeAfterSecureSignIn | Should -Be $true
        $body.PSObject.Properties['state'] | Should -BeNullOrEmpty
    }

    It 'adds the Password setting when the tenant does not return the preview property yet' {
        $script:mockCurrentInfo = [pscustomobject]@{ id = 'Password'; state = 'enabled' }

        Set-CIPPAuthenticationPolicy -Tenant 'contoso.onmicrosoft.com' -AuthenticationMethodId 'Password' `
            -Enabled $true -PasswordAllowChangeAfterSecureSignIn $true

        ($script:lastBody | ConvertFrom-Json).allowPasswordChangeAfterSecureSignIn | Should -Be $true
    }

    It 'never changes the state of the Password method, even when asked to disable it' {
        # A "Disable Policy" click or a stray Enabled = $false from a standard must not be able
        # to switch passwords off for the tenant.
        $script:mockCurrentInfo = [pscustomobject]@{
            id                                   = 'Password'
            state                                = 'enabled'
            allowPasswordChangeAfterSecureSignIn = $true
        }

        $Result = Set-CIPPAuthenticationPolicy -Tenant 'contoso.onmicrosoft.com' -AuthenticationMethodId 'Password' -Enabled $false

        $body = $script:lastBody | ConvertFrom-Json
        $body.PSObject.Properties['state'] | Should -BeNullOrEmpty
        $body.allowPasswordChangeAfterSecureSignIn | Should -Be $true
        $Result | Should -Match 'state to unchanged'
    }

    It 'never writes include or exclude targets on the Password method' {
        $script:mockCurrentInfo = [pscustomobject]@{ id = 'Password'; state = 'enabled'; allowPasswordChangeAfterSecureSignIn = $false }

        Set-CIPPAuthenticationPolicy -Tenant 'contoso.onmicrosoft.com' -AuthenticationMethodId 'Password' `
            -Enabled $true -GroupIds @('group-a') -ExcludeGroupIds @('group-b')

        $body = $script:lastBody | ConvertFrom-Json
        $body.PSObject.Properties['includeTargets'] | Should -BeNullOrEmpty
        $body.PSObject.Properties['excludeTargets'] | Should -BeNullOrEmpty
    }
}
