# Pester tests for the alias handling of the Edit User and Add User pages.
#
# Graph has no "add alias" call: setting mail makes that address the primary one and keeps the old one as an alias.
# The functions set mail once per alias, so the primary address has to be put back whatever happens in between.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $CorePath = Join-Path $RepoRoot 'Modules/CIPPCore/Public'

    function New-GraphGetRequest { param($uri, $tenantid) }
    function New-GraphPostRequest { param($uri, $tenantid, $type, $body) }
    function Write-LogMessage { param($headers, $API, $tenant, $message, $Sev, $LogData) }
    function Get-CippException { param($Exception) @{ NormalizedError = "$Exception" } }

    . (Join-Path $CorePath 'Set-CIPPUser.ps1')
    . (Join-Path $CorePath 'Add-CIPPAlias.ps1')

    function New-TestUserObj {
        param($AddedAliases, $Username = 'user')
        [pscustomobject]@{
            id           = 'user-guid'
            tenantFilter = 'contoso.com'
            username     = $Username
            Domain       = 'contoso.com'
            DisplayName  = 'Test User'
            AddedAliases = $AddedAliases
        }
    }
}

Describe 'User aliases' {
    BeforeEach {
        $script:Mail = 'user@contoso.com'
        $script:Tried = [System.Collections.Generic.List[string]]::new()
        Mock -CommandName New-GraphGetRequest -MockWith { [pscustomobject]@{ mail = $script:Mail; userPrincipalName = 'user@contoso.com' } }
        Mock -CommandName New-GraphPostRequest -MockWith {
            $Patch = $body | ConvertFrom-Json
            if ($Patch.PSObject.Properties.Name -notcontains 'mail') { return }
            $script:Tried.Add($Patch.mail)
            if ($Patch.mail -eq 'taken@contoso.com') { throw 'proxyAddresses already exists' }
            if (-not $Patch.mail) { throw 'Invalid value specified for property mail' }
            $script:Mail = $Patch.mail
        }
    }

    It 'Edit User keeps the primary address when a later alias is refused' {
        $Result = Set-CIPPUser -UserObj (New-TestUserObj "new@contoso.com`ntaken@contoso.com")
        $script:Mail | Should -Be 'user@contoso.com'
        $Result.Results -join ' ' | Should -Match 'Failed to add aliases.*already exists'
    }

    It 'Add User keeps the primary address when a later alias is refused' {
        { Add-CIPPAlias -User 'user@contoso.com' -Aliases 'new@contoso.com', 'taken@contoso.com' -TenantFilter 'contoso.com' } | Should -Throw '*already exists*'
        $script:Mail | Should -Be 'user@contoso.com'
    }

    It 'Edit User ignores an empty line after the last alias' {
        $Result = Set-CIPPUser -UserObj (New-TestUserObj "new@contoso.com`n")
        $script:Tried | Should -Be @('new@contoso.com', 'user@contoso.com')
        $Result.Results | Should -Contain 'Success. Added aliases to user.'
    }

    It 'Edit User keeps a primary address that differs from the sign-in name' {
        $script:Mail = 'renamed@contoso.com'
        $null = Set-CIPPUser -UserObj (New-TestUserObj 'new@contoso.com')
        $script:Tried | Should -Be @('new@contoso.com', 'renamed@contoso.com')
    }

    It 'Edit User moves the primary address along when the sign-in name changes too' {
        $null = Set-CIPPUser -UserObj (New-TestUserObj 'new@contoso.com' 'newname')
        $script:Mail | Should -Be 'newname@contoso.com'
    }

    It 'Edit User keeps the primary address when the new sign-in name is refused' {
        Mock -CommandName New-GraphPostRequest -ParameterFilter { $body -like '*userPrincipalName*' } -MockWith { throw 'userPrincipalName already exists' }
        $null = Set-CIPPUser -UserObj (New-TestUserObj 'new@contoso.com' 'newname')
        $script:Mail | Should -Be 'user@contoso.com'
    }
}
