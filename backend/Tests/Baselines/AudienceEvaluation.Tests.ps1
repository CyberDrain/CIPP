BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    Add-Type -Path (Join-Path $RepoRoot 'Shared/CIPPSharp/bin/CIPPSharp.dll')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Baselines/Get-CIPPAudiencePropertyCatalog.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Baselines/Invoke-CIPPAudienceEvaluation.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Baselines/Resolve-CIPPAudienceNode.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Baselines/Get-CIPPAudienceGroupMember.ps1')
    function New-CIPPDbRequest { param($TenantFilter, $Type, $Fields, [switch]$AsDictionary) }
    function Get-CIPPDbItem { param($TenantFilter, $Partition, $Type, [switch]$CountsOnly) }
    function Get-Tenants { param($TenantFilter) [PSCustomObject]@{ defaultDomainName = 'contoso.com' } }
    function Test-CIPPStandardLicense { param($StandardName, $TenantFilter, $Preset, [switch]$SkipLog) }
    function Get-CIPPTenantCapabilities { param($TenantFilter) }

    $script:GlobalAdmin = '62e90394-69f5-4237-9190-012177145e10'
    $script:Cache = @{
        Users    = @(
            [PSCustomObject]@{ id = 'u1'; userPrincipalName = 'jane@contoso.com'; displayName = 'Jane'; department = 'Sales'; accountEnabled = $true; userType = 'Member'
                createdDateTime = [datetime]::UtcNow.AddDays(-10); assignedLicenses = @([PSCustomObject]@{ skuId = 's1' }); manager = [PSCustomObject]@{ id = 'm1'; userPrincipalName = 'boss@contoso.com' }
                signInActivity = [PSCustomObject]@{ lastSignInDateTime = [datetime]::UtcNow.AddDays(-200) }
            }
            [PSCustomObject]@{ id = 'u2'; userPrincipalName = 'bob@contoso.com'; displayName = 'Bob'; department = 'sales'; accountEnabled = $false; userType = 'Member'
                createdDateTime = [datetime]::UtcNow.AddDays(-400); assignedLicenses = @([PSCustomObject]@{ skuId = 's1' }, [PSCustomObject]@{ skuId = 's2' })
            }
            [PSCustomObject]@{ id = 'u3'; userPrincipalName = 'amy@contoso.com'; displayName = 'Amy'; department = 'IT'; accountEnabled = $true; userType = 'Member'
                createdDateTime = [datetime]::UtcNow.AddDays(-400); assignedLicenses = @()
                signInActivity = [PSCustomObject]@{ lastSignInDateTime = [datetime]::UtcNow.AddDays(-5) }
            }
            [PSCustomObject]@{ id = 'u4'; userPrincipalName = 'guest@fabrikam.com'; displayName = 'Guest'; accountEnabled = $true; userType = 'Guest'; createdDateTime = [datetime]::UtcNow.AddDays(-400) }
        )
        MFAState = @(
            [PSCustomObject]@{ ID = 'u1'; MFARegistration = $true; MFACapable = $true }
            [PSCustomObject]@{ ID = 'u2'; MFARegistration = $false; MFACapable = $false }
            [PSCustomObject]@{ ID = 'u3'; MFARegistration = $true; MFACapable = $true }
        )
        Roles    = @(
            [PSCustomObject]@{ roleTemplateId = $script:GlobalAdmin; members = @([PSCustomObject]@{ id = 'u3' }, [PSCustomObject]@{ id = 'sp1' }, [PSCustomObject]@{ id = 'g4' }) }
            [PSCustomObject]@{ roleTemplateId = 'reader'; members = @() }
        )
        Groups   = @(
            [PSCustomObject]@{ id = 'g1'; displayName = 'Staff'; groupTypes = @(); members = @([PSCustomObject]@{ id = 'u1' }, [PSCustomObject]@{ id = 'g2' }, [PSCustomObject]@{ id = 'device1' }) }
            [PSCustomObject]@{ id = 'g2'; displayName = 'Managers'; groupTypes = @(); members = @([PSCustomObject]@{ id = 'u2' }, [PSCustomObject]@{ id = 'g1' }) }
            [PSCustomObject]@{ id = 'g3'; groupTypes = @('DynamicMembership'); members = @() }
            [PSCustomObject]@{ id = 'g4'; displayName = 'staff'; groupTypes = @(); members = @([PSCustomObject]@{ id = 'u1' }) }
        )
        RiskyUsers = @(
            [PSCustomObject]@{ id = 'u2'; riskLevel = 'high' }
        )
    }
    $script:Sales = [PSCustomObject]@{ match = 'all'; conditions = @([PSCustomObject]@{ property = 'department'; operator = 'eq'; value = 'Sales' }) }

    function Get-MemberId($Rule, $Audiences = @{}) {
        @((Invoke-CIPPAudienceEvaluation -TenantFilter 'contoso.com' -Rule $Rule -Audiences $Audiences).MemberIds | Sort-Object)
    }
    function Rule($Conditions, $Match = 'all') { [PSCustomObject]@{ match = $Match; conditions = @($Conditions) } }
    function Cond($Property, $Operator, $Value) { [PSCustomObject]@{ property = $Property; operator = $Operator; value = $Value } }
}

Describe 'Invoke-CIPPAudienceEvaluation' {
    BeforeEach {
        # Rows go through the real projection and dictionary read, as the cache would return them.
        Mock New-CIPPDbRequest { foreach ($Row in $script:Cache[$Type]) { [CIPP.CippJson]::ConvertFromJsonToDictionary([CIPP.CippJson]::ToJson($Row, 10), [string[]]$Fields) } }
        Mock Get-CIPPDbItem { [PSCustomObject]@{ DataCount = 1 } }
        Mock Test-CIPPStandardLicense { $true }
        Mock Get-CIPPTenantCapabilities { [PSCustomObject]@{} }
    }

    It 'matches <Name>' -ForEach @(
        @{ Name = 'a string, case-insensitively'; Conditions = @(@{ p = 'department'; o = 'eq'; v = 'Sales' }); Expected = @('u1', 'u2') }
        @{ Name = 'a boolean'; Conditions = @(@{ p = 'accountEnabled'; o = 'eq'; v = $false }); Expected = @('u2') }
        @{ Name = 'every condition of an all group'; Conditions = @(@{ p = 'department'; o = 'eq'; v = 'Sales' }, @{ p = 'accountEnabled'; o = 'eq'; v = $true }); Expected = @('u1') }
        @{ Name = 'a value list'; Conditions = @(@{ p = 'department'; o = 'in'; v = @('IT', 'Finance') }); Expected = @('u3') }
        @{ Name = 'a missing value'; Conditions = @(@{ p = 'department'; o = 'notExists'; v = $null }); Expected = @('u4') }
        @{ Name = 'any of several licences'; Conditions = @(@{ p = 'license'; o = 'containsAny'; v = @('s2', 'nope') }); Expected = @('u2') }
        @{ Name = 'all of several licences'; Conditions = @(@{ p = 'license'; o = 'containsAll'; v = @('s1', 's2') }); Expected = @('u2') }
        @{ Name = 'no licence'; Conditions = @(@{ p = 'license'; o = 'isEmpty'; v = $null }); Expected = @('u3', 'u4') }
        @{ Name = 'a nested path'; Conditions = @(@{ p = 'manager'; o = 'eq'; v = 'BOSS@contoso.com' }); Expected = @('u1') }
        @{ Name = 'an old sign-in, never a missing one'; Conditions = @(@{ p = 'lastSignIn'; o = 'olderThan'; v = 'P90D' }); Expected = @('u1') }
        @{ Name = 'a recent creation date'; Conditions = @(@{ p = 'createdDateTime'; o = 'newerThan'; v = 'P30D' }); Expected = @('u1') }
        @{ Name = 'a joined cache, reading a missing row as not registered'; Conditions = @(@{ p = 'mfaRegistered'; o = 'eq'; v = $false }); Expected = @('u2', 'u4') }
        @{ Name = 'only users with a risk row as having a risk level'; Conditions = @(@{ p = 'riskLevel'; o = 'exists'; v = $null }); Expected = @('u2') }
        @{ Name = 'users with no risk row as risk level none'; Conditions = @(@{ p = 'riskLevel'; o = 'eq'; v = 'none' }); Expected = @('u1', 'u3', 'u4') }
        @{ Name = 'an admin role held directly or through a group, users only'; Conditions = @(@{ p = 'adminRole'; o = 'containsAny'; v = @('62e90394-69f5-4237-9190-012177145e10') }); Expected = @('u1', 'u3') }
        @{ Name = 'direct and nested group members, users only'; Conditions = @(@{ p = 'groupMember'; o = 'in'; v = @('g1') }); Expected = @('u1', 'u2') }
        @{ Name = 'users outside a group and the groups nested in it'; Conditions = @(@{ p = 'groupMember'; o = 'notIn'; v = @('g2') }); Expected = @('u3', 'u4') }
        @{ Name = 'a picker option object'; Conditions = @(@{ p = 'groupMember'; o = 'in'; v = @([PSCustomObject]@{ label = 'Group 2'; value = 'g2' }) }); Expected = @('u1', 'u2') }
    ) {
        $Rule = Rule @(foreach ($C in $Conditions) { Cond $C.p $C.o $C.v })
        Get-MemberId $Rule | Should -Be $Expected
    }

    It 'unions an any group' {
        $Rule = Rule @((Cond 'department' 'eq' 'IT'), (Cond 'license' 'containsAny' @('s2'))) 'any'
        Get-MemberId $Rule | Should -Be @('u2', 'u3')
    }

    It 'refuses negate on a <_>, which has opposite operators instead' -ForEach @('condition', 'group') {
        $Negated = if ($_ -eq 'group') { Rule @(Cond 'userType' 'eq' 'Guest') } else { Cond 'userType' 'eq' 'Guest' }
        $Negated | Add-Member -NotePropertyName negate -NotePropertyValue $true
        { Invoke-CIPPAudienceEvaluation -TenantFilter 'contoso.com' -Rule (Rule @($Negated)) } | Should -Throw -ExceptionType ([System.ArgumentException]) -ExpectedMessage '*opposite operator*'
    }

    It 'finds a group by its display name, and refuses a name that matches several groups or none' {
        Get-MemberId (Rule @(Cond 'groupMember' 'in' @('MANAGERS'))) | Should -Be @('u1', 'u2')
        { Get-MemberId (Rule @(Cond 'groupMember' 'in' @('Staff'))) } | Should -Throw -ExceptionType ([System.ArgumentException]) -ExpectedMessage "*2 groups*named 'Staff'*id*"
        { Get-MemberId (Rule @(Cond 'groupMember' 'in' @('Nobody'))) } | Should -Throw -ExceptionType ([System.Management.Automation.ItemNotFoundException]) -ExpectedMessage "*No group named 'Nobody'*"
    }

    It 'reads no Groups cache for a group condition that names only audiences' {
        $Audiences = @{ sales = [PSCustomObject]@{ GUID = 'sales'; name = 'Sales'; rules = [PSCustomObject]@{ users = $script:Sales } } }
        $null = Get-MemberId (Rule @(Cond 'groupMember' 'in' @('audience:sales'))) $Audiences
        Should -Invoke New-CIPPDbRequest -Times 0 -ParameterFilter { $Type -eq 'Groups' }
    }

    It 'refuses a standalone audience condition' {
        { Invoke-CIPPAudienceEvaluation -Rule (Rule @([PSCustomObject]@{ audience = 'sales'; operator = 'memberOf' })) -Audiences @{} -ValidateOnly } |
            Should -Throw -ExceptionType ([System.ArgumentException]) -ExpectedMessage "*Member of group*"
    }

    It 'nests groups' {
        $Rule = Rule @((Cond 'accountEnabled' 'eq' $true), (Rule @((Cond 'department' 'eq' 'IT'), (Cond 'userType' 'eq' 'Guest')) 'any'))
        Get-MemberId $Rule | Should -Be @('u3', 'u4')
    }

    It 'composes audiences by reference, and refuses the retired exclusion list' {
        $Audiences = @{ 'sales' = $script:Sales }
        Get-MemberId (Rule @((Cond 'groupMember' 'in' @('audience:sales')), (Cond 'accountEnabled' 'eq' $true))) $Audiences | Should -Be @('u1')
        Get-MemberId (Rule @(Cond 'groupMember' 'notIn' @('audience:sales'))) $Audiences | Should -Be @('u3', 'u4')
        $Excluding = Rule @(Cond 'accountEnabled' 'eq' $true)
        $Excluding | Add-Member -NotePropertyName exclude -NotePropertyValue @([PSCustomObject]@{ audience = 'sales' })
        { Get-MemberId $Excluding $Audiences } | Should -Throw -ExceptionType ([System.ArgumentException]) -ExpectedMessage '*is not a member of*'
    }

    It 'reads only the caches and fields the rule uses' {
        $null = Get-MemberId (Rule @((Cond 'license' 'containsAny' @('s1')), (Cond 'manager' 'exists' $null)))
        Should -Invoke New-CIPPDbRequest -Times 1 -Exactly
        Should -Invoke New-CIPPDbRequest -Times 1 -Exactly -ParameterFilter {
            $Type -eq 'Users' -and $Fields -contains 'assignedLicenses.skuId' -and $Fields -contains 'manager.userPrincipalName' -and $Fields -notcontains 'department'
        }
    }

    It 'breaks a preview down by user: members first, with the conditions each fails' {
        $Rule = Rule @((Cond 'department' 'eq' 'Sales'), (Cond 'accountEnabled' 'eq' $true))
        $Result = Invoke-CIPPAudienceEvaluation -TenantFilter 'contoso.com' -Rule $Rule -Breakdown
        $Result.Total | Should -Be 4
        @($Result.ConditionCounts) | Should -Be @(2, 3)
        @($Result.Objects.userPrincipalName) | Should -Be @('jane@contoso.com', 'bob@contoso.com', 'amy@contoso.com', 'guest@fabrikam.com')
        @($Result.Objects.member) | Should -Be @($true, $false, $false, $false)
        @($Result.Objects[0].failed).Count | Should -Be 0
        @($Result.Objects[1].failed) | Should -Be @(1)
        @($Result.Objects[2].failed) | Should -Be @(0)

        (Invoke-CIPPAudienceEvaluation -TenantFilter 'contoso.com' -Rule $Rule).Objects | Should -BeNullOrEmpty
    }

    It 'rejects <Name>' -ForEach @(
        @{ Name = 'an unknown property'; Rule = { Rule @(Cond 'favouriteColour' 'eq' 'blue') } }
        @{ Name = 'an operator the property does not support'; Rule = { Rule @(Cond 'accountEnabled' 'contains' 'tr') } }
        @{ Name = 'a duration that is not ISO 8601'; Rule = { Rule @(Cond 'createdDateTime' 'olderThan' '90 days') } }
        @{ Name = 'an empty value list'; Rule = { Rule @(Cond 'department' 'in' @()) } }
        @{ Name = 'an empty group'; Rule = { [PSCustomObject]@{ match = 'all'; conditions = @() } } }
        @{ Name = 'a dynamic group'; Rule = { Rule @(Cond 'groupMember' 'in' @('g3')) } }
        @{ Name = 'an empty text that would match everyone'; Rule = { Rule @(Cond 'department' 'startsWith' '') } }
        @{ Name = 'a comparison without a value'; Rule = { Rule @(Cond 'department' 'eq' $null) } }
        @{ Name = 'a boolean that is not true or false'; Rule = { Rule @(Cond 'accountEnabled' 'eq' 'yes') } }
        @{ Name = 'a negative duration'; Rule = { Rule @(Cond 'createdDateTime' 'olderThan' '-P1D') } }
        @{ Name = 'a duration too long to subtract from today'; Rule = { Rule @(Cond 'createdDateTime' 'olderThan' 'P9999Y') } }
        @{ Name = 'a picker option with an empty value'; Rule = { Rule @(Cond 'department' 'in' @([PSCustomObject]@{ value = '' })) } }
    ) {
        $Built = & $Rule
        { Invoke-CIPPAudienceEvaluation -TenantFilter 'contoso.com' -Rule $Built } | Should -Throw -ExceptionType ([System.ArgumentException])
    }

    It 'validates a rule without a tenant or any cache read' {
        Invoke-CIPPAudienceEvaluation -Rule (Rule @(Cond 'department' 'eq' 'Sales')) -ValidateOnly | Should -BeNullOrEmpty
        { Invoke-CIPPAudienceEvaluation -Rule (Rule @(Cond 'nope' 'eq' 'x')) -ValidateOnly } | Should -Throw -ExceptionType ([System.ArgumentException])
        { Invoke-CIPPAudienceEvaluation -Rule (Rule @(Cond 'department' 'eq' 'Sales')) } | Should -Throw -ExceptionType ([System.ArgumentException])
        Should -Invoke New-CIPPDbRequest -Times 0 -Exactly
    }

    It 'refuses an audience being saved that leads back to itself' {
        $Audiences = @{ 'b' = [PSCustomObject]@{ GUID = 'b'; name = 'B'; rules = [PSCustomObject]@{ users = (Rule @((Cond 'groupMember' 'in' @('audience:a')))) } } }
        { Invoke-CIPPAudienceEvaluation -Rule (Rule @((Cond 'groupMember' 'in' @('audience:b')))) -Audiences $Audiences -AudienceId 'a' -ValidateOnly } |
            Should -Throw -ExceptionType ([System.ArgumentException])
    }

    It 'uses saved templates as audiences' {
        $Templates = @{ 'sales' = [PSCustomObject]@{ GUID = 'sales'; name = 'Sales'; rules = [PSCustomObject]@{ users = $script:Sales } } }
        $Result = Invoke-CIPPAudienceEvaluation -TenantFilter 'contoso.com' -Rule (Rule @((Cond 'groupMember' 'in' @('audience:sales')))) -Audiences $Templates
        $Result.Count | Should -Be 2
        @($Result.MemberNames) | Should -Be @('jane@contoso.com', 'bob@contoso.com')
    }

    It 'rejects audiences that refer to each other' {
        $Audiences = @{
            a = Rule @((Cond 'groupMember' 'in' @('audience:b')))
            b = Rule @((Cond 'groupMember' 'in' @('audience:a')))
        }
        { Invoke-CIPPAudienceEvaluation -TenantFilter 'contoso.com' -Rule $Audiences.a -Audiences $Audiences } | Should -Throw -ExceptionType ([System.ArgumentException])
    }

    It 'reports <Name> as not found' -ForEach @(
        @{ Name = 'an unknown audience'; Rule = { Rule @((Cond 'groupMember' 'in' @('audience:missing'))) } }
        @{ Name = 'a group the cache does not hold'; Rule = { Rule @(Cond 'groupMember' 'in' @('nope')) } }
    ) {
        $Built = & $Rule
        { Invoke-CIPPAudienceEvaluation -TenantFilter 'contoso.com' -Rule $Built } | Should -Throw -ExceptionType ([System.Management.Automation.ItemNotFoundException])
    }

    It 'accepts a duration from a picker option' {
        Get-MemberId (Rule @(Cond 'createdDateTime' 'olderThan' ([PSCustomObject]@{ value = 'P90D' }))) | Should -Be @('u2', 'u3', 'u4')
    }

    It 'does not read rows a collector left behind when its last run found nothing' {
        Mock Get-CIPPDbItem { [PSCustomObject]@{ DataCount = if ($Type -eq 'RiskyUsers') { 0 } else { 1 } } }
        Get-MemberId (Rule @(Cond 'riskLevel' 'eq' 'high')) | Should -BeNullOrEmpty
        Should -Invoke New-CIPPDbRequest -Times 0 -Exactly -ParameterFilter { $Type -eq 'RiskyUsers' }
    }

    It 'returns the licence presets a rule needs when validating it' {
        Invoke-CIPPAudienceEvaluation -Rule (Rule @((Cond 'mfaRegistered' 'eq' $true), (Cond 'riskLevel' 'eq' 'high'), (Cond 'mfaCapable' 'eq' $true))) -ValidateOnly |
            Sort-Object | Should -Be @('Entra', 'EntraP2')
    }

    It 'reports a group as not found when the Groups cache is empty' {
        Mock Get-CIPPDbItem { [PSCustomObject]@{ DataCount = if ($Type -eq 'Groups') { 0 } else { 1 } } }
        { Get-MemberId (Rule @(Cond 'groupMember' 'in' @('g1'))) } | Should -Throw -ExceptionType ([System.Management.Automation.ItemNotFoundException])
    }

    It 'refuses a cache that was never collected, but reads a collected empty one as no data' {
        Mock New-CIPPDbRequest { if ($Type -eq 'MFAState') { @() } else { $script:Cache[$Type] } }
        Mock Get-CIPPDbItem { }
        { Get-MemberId (Rule @(Cond 'mfaRegistered' 'eq' $true)) } | Should -Throw -ExceptionType ([System.Management.Automation.ItemNotFoundException])
        Mock Get-CIPPDbItem { [PSCustomObject]@{ DataCount = if ($Type -eq 'RiskyUsers') { 0 } else { 1 } } }
        Get-MemberId (Rule @(Cond 'riskLevel' 'eq' 'high')) | Should -BeNullOrEmpty
    }

    It 'refuses sign-in rules when no user has sign-in data' {
        Mock New-CIPPDbRequest { if ($Type -eq 'Users') { @($script:Cache.Users[1]) } else { $script:Cache[$Type] } }
        { Get-MemberId (Rule @(Cond 'lastSignIn' 'olderThan' 'P90D')) } | Should -Throw -ExceptionType ([System.Management.Automation.ItemNotFoundException])
    }

    It 'refuses MFA registration rules when no user has registration data, instead of reading everyone as unregistered' {
        Mock New-CIPPDbRequest { if ($Type -eq 'MFAState') { [PSCustomObject]@{ ID = 'u1'; MFARegistration = $null } } else { $script:Cache[$Type] } }
        { Get-MemberId (Rule @(Cond 'mfaRegistered' 'eq' $false)) } | Should -Throw -ExceptionType ([System.Management.Automation.ItemNotFoundException])
    }

    It 'reports a failed licence lookup as an error, not as unlicensed' {
        Mock Get-CIPPTenantCapabilities { throw 'AADSTS53003: blocked by Conditional Access' }
        Mock Test-CIPPStandardLicense { $false }
        $Thrown = try { Get-MemberId (Rule @(Cond 'riskLevel' 'eq' 'high')) } catch { $_.Exception }
        $Thrown | Should -Not -BeOfType [System.ArgumentException]
        $Thrown.Message | Should -BeLike '*Could not check the licences*AADSTS53003*'
        Get-MemberId (Rule @(Cond 'department' 'eq' 'IT')) | Should -Be @('u3')
    }

    It 'refuses a rule the tenant is not licensed for and checks each licence once' {
        Mock Test-CIPPStandardLicense { $Preset -ne 'EntraP2' }
        { Get-MemberId (Rule @(Cond 'riskLevel' 'eq' 'high')) } | Should -Throw -ExceptionType ([System.ArgumentException]) -ExpectedMessage '*Entra ID P2*'
        Get-MemberId (Rule @((Cond 'mfaRegistered' 'eq' $true), (Cond 'mfaCapable' 'eq' $true), (Cond 'department' 'eq' 'Sales'))) | Should -Be @('u1')
        Should -Invoke Test-CIPPStandardLicense -Times 1 -Exactly -ParameterFilter { $Preset -eq 'Entra' }
    }
}
