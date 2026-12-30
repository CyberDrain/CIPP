# The privileged-user check covers the user id, so copy groups, manager and sponsor must not act on another account
# through the username and domain in the same request.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    function New-GraphGetRequest { param($uri, $tenantid) }
    function New-GraphPostRequest { param($uri, $tenantid, $type, $body) }
    function Set-CIPPCopyGroupMembers { param($Headers, $CopyFromId, $UserID, $TenantFilter, [switch]$SkipRoleAssignable) }
    function Test-CippPrivilegedUserRestricted { $true }
    function Set-CIPPManager { param($Users, $Manager, $TenantFilter, $Headers) }
    function Set-CIPPSponsor { param($Users, $Sponsor, $TenantFilter, $Headers) }
    function Write-LogMessage { param($headers, $API, $tenant, $message, $Sev, $LogData) }
    function Get-CippException { param($Exception) @{ NormalizedError = "$Exception" } }
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Set-CIPPUser.ps1')

    $script:UserObj = [pscustomobject]@{
        id           = 'user-guid'
        tenantFilter = 'contoso.com'
        username     = 'admin'
        Domain       = 'contoso.com'
        DisplayName  = 'Test User'
        CopyFrom     = @{ value = 'source-guid' }
        setManager   = @{ value = 'manager-guid' }
        setSponsor   = @{ value = 'sponsor-guid' }
    }
}

Describe 'Set-CIPPUser target of copy groups, manager and sponsor' {
    BeforeEach {
        Mock Set-CIPPCopyGroupMembers { @{ Success = @(); Error = @() } }
        Mock Set-CIPPManager { @{ Result = 'manager' } }
        Mock Set-CIPPSponsor { @{ Result = 'sponsor' } }
    }

    It 'uses the new sign-in name when the edit went through' {
        Mock New-GraphPostRequest { }
        $null = Set-CIPPUser -UserObj $script:UserObj

        Should -Invoke Set-CIPPCopyGroupMembers -Times 1 -ParameterFilter { $UserID -eq 'admin@contoso.com' }
        Should -Invoke Set-CIPPManager -Times 1 -ParameterFilter { $Users -eq 'admin@contoso.com' }
        Should -Invoke Set-CIPPSponsor -Times 1 -ParameterFilter { $Users -eq 'admin@contoso.com' }
    }

    It 'uses the user id when the sign-in name in the request was refused' {
        Mock New-GraphPostRequest { throw 'Another object with the same value for property userPrincipalName already exists.' }
        $null = Set-CIPPUser -UserObj $script:UserObj

        Should -Invoke Set-CIPPCopyGroupMembers -Times 1 -ParameterFilter { $UserID -eq 'user-guid' }
        Should -Invoke Set-CIPPManager -Times 1 -ParameterFilter { $Users -eq 'user-guid' }
        Should -Invoke Set-CIPPSponsor -Times 1 -ParameterFilter { $Users -eq 'user-guid' }
    }
}
