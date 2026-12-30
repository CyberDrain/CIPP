# Group owners: each entry is resolved in the tenant (an object id, an application ID to its enterprise app, a sign-in
# name to a user), set when the group is created, and added to an existing template group when missing.

BeforeAll {
    $script:RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    function Write-LogMessage { param($API, $tenant, $message, $Sev, $LogData, $User) }
    function New-GraphBulkRequest { param($tenantid, $Requests) }
    function New-GraphGetRequest { param($uri, $tenantid) }
    function New-GraphPostRequest { param($uri, $tenantid, $type, $body) }
    function New-ExoRequest { param($tenantid, $cmdlet, $cmdParams) }
    function Test-CIPPStandardLicense { param($StandardName, $TenantFilter, $Preset, [switch]$SkipLog) $true }
    function Get-CIPPTable { param($tablename) @{} }
    function Get-CIPPAzDataTableEntity { param($Filter) }
    function Add-CIPPAzDataTableEntity { param($Entity, [switch]$Force) }
    function Get-CippException { param($Exception) @{ NormalizedError = "$($Exception.Exception.Message)" } }
    function Get-CIPPTextReplacement { param($TenantFilter, $Text) $Text.Replace('%tenantfilter%', $TenantFilter) }
    function Test-CippPrivilegedUserRestricted { $false }
    . (Join-Path $script:RepoRoot 'Modules/CIPPCore/Public/Resolve-CIPPGroupOwner.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPCore/Public/New-CIPPGroup.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public/Executors/Invoke-CIPPBaselineGroupTemplate.ps1')

    $script:Tenant = 'contoso.onmicrosoft.com'
    $script:AppId = 'f1346770-5b25-470b-88bd-d5744ab7952c'
    $script:UserId = '09abd3a1-cea6-4ed8-9ab3-bdd877812408'
    function New-Template {
        param($GroupType = 'generic')
        [PSCustomObject]@{
            displayName = 'Autopilot Devices'; description = 'd'; groupType = $GroupType; username = 'autopilot'
            owners      = @([PSCustomObject]@{ label = 'Intune Provisioning Client'; value = $script:AppId }, [PSCustomObject]@{ label = 'admin@contoso.com'; value = 'admin@contoso.com' })
        }
    }
}

Describe 'Group owners' {
    BeforeEach {
        Mock New-GraphPostRequest { @{ id = 'new-group' } }
        Mock New-GraphGetRequest { @(@{ id = 'user-1' }) }
        Mock New-ExoRequest { @{ Identity = 'dl-1' } }
        Mock New-GraphBulkRequest {
            foreach ($Request in $Requests) {
                switch -Wildcard ($Request.url) {
                    "servicePrincipals(appId='$($script:AppId)')*" { @{ id = $Request.id; status = 200; body = @{ id = 'sp-1' } } }
                    "directoryObjects/$($script:UserId)*" { @{ id = $Request.id; status = 200; body = @{ id = $script:UserId } } }
                    'users/admin%40contoso.com*' { @{ id = $Request.id; status = 200; body = @{ id = 'user-1' } } }
                    default { @{ id = $Request.id; status = 404; body = @{ error = @{ message = 'Not found' } } } }
                }
            }
        }
    }

    It 'resolves an application ID, an object id and a sign-in name' {
        Resolve-CIPPGroupOwner -TenantFilter $script:Tenant -Owners @($script:AppId, @{ label = 'Test'; value = $script:UserId }, 'admin@contoso.com') |
            Should -Be @('sp-1', $script:UserId, 'user-1')
    }

    It 'names every owner the tenant does not have' {
        { Resolve-CIPPGroupOwner -TenantFilter $script:Tenant -Owners @('missing@contoso.com', 'admin@contoso.com', '11111111-1111-1111-1111-111111111111') } |
            Should -Throw '*not found in the tenant: missing@contoso.com, 11111111-1111-1111-1111-111111111111'
    }

    It 'fills in variables in a sign-in name' {
        Resolve-CIPPGroupOwner -TenantFilter 'contoso.com' -Owners @('admin@%tenantfilter%') | Should -Be 'user-1'
    }

    It 'makes no lookups without owners' {
        Resolve-CIPPGroupOwner -TenantFilter $script:Tenant -Owners $null | Should -BeNullOrEmpty
        Should -Invoke New-GraphBulkRequest -Times 0
    }

    It 'creates a template group with the owners bound as directory objects' {
        Invoke-CIPPBaselineGroupTemplate -TenantFilter $script:Tenant -Current ([PSCustomObject]@{ templateBody = (New-Template); existingGroup = $null })
        Should -Invoke New-GraphPostRequest -Times 1 -Exactly -ParameterFilter {
            $uri -like '*/beta/groups' -and ($body | ConvertFrom-Json).'owners@odata.bind' -join ',' -eq 'https://graph.microsoft.com/v1.0/directoryObjects/sp-1,https://graph.microsoft.com/v1.0/directoryObjects/user-1'
        }
    }

    It 'does not create the group when an owner is missing' {
        $Template = New-Template
        $Template.owners = @('missing@contoso.com')
        { Invoke-CIPPBaselineGroupTemplate -TenantFilter $script:Tenant -Current ([PSCustomObject]@{ templateBody = $Template; existingGroup = $null }) } |
            Should -Throw '*not found in the tenant: missing@contoso.com'
        Should -Invoke New-GraphPostRequest -Times 0
    }

    It 'adds only the owners an existing group is missing' {
        Invoke-CIPPBaselineGroupTemplate -TenantFilter $script:Tenant -Current ([PSCustomObject]@{ templateBody = (New-Template); existingGroup = [PSCustomObject]@{ id = 'g1'; description = 'd' } })
        Should -Invoke New-GraphGetRequest -Times 1 -Exactly -ParameterFilter { $uri -like '*/beta/groups/g1/owners*' }
        Should -Invoke New-GraphPostRequest -Times 1 -Exactly
        Should -Invoke New-GraphPostRequest -Times 1 -Exactly -ParameterFilter { $uri -like '*/groups/g1/owners/$ref' -and $body -like '*directoryObjects/sp-1*' }
    }

    It 'leaves owners off groups Exchange creates' {
        Invoke-CIPPBaselineGroupTemplate -TenantFilter $script:Tenant -Current ([PSCustomObject]@{ templateBody = (New-Template -GroupType 'distribution'); existingGroup = $null })
        Should -Invoke New-GraphBulkRequest -Times 0
        Should -Invoke New-ExoRequest -Times 1 -Exactly -ParameterFilter { $cmdlet -eq 'New-DistributionGroup' -and -not $cmdParams.ContainsKey('ManagedBy') }
    }

    It 'refuses a role-assignable group with owners for a caller without the privileged user permission' {
        Mock Test-CippPrivilegedUserRestricted { $true }

        $Result = New-CIPPGroup -GroupObject (New-Template -GroupType 'azurerole') -TenantFilter $script:Tenant -APIName 'AddGroup'

        $Result.Success | Should -BeFalse
        $Result.Message | Should -BeLike '*Identity.PrivilegedUser.ReadWrite*'
        Should -Invoke New-GraphPostRequest -Times 0
    }

    It 'still creates a role-assignable group with owners for a caller with the permission' {
        $Result = New-CIPPGroup -GroupObject (New-Template -GroupType 'azurerole') -TenantFilter $script:Tenant -APIName 'AddGroup'

        $Result.Success | Should -BeTrue
        Should -Invoke New-GraphPostRequest -Times 1 -Exactly -ParameterFilter { ($body | ConvertFrom-Json).isAssignableToRole -eq $true }
    }
}
