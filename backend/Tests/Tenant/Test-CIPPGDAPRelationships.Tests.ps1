# Membership follows the stored mappings by group id; only unmapped roles are checked by default name.

BeforeAll {
    $BackendRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    . (Join-Path $BackendRoot 'Modules/CIPPCore/Public/Test-CIPPGDAPRelationships.ps1')

    function Get-CIPPTable { param($TableName) }
    function Get-CIPPAzDataTableEntity { param($Context, $Filter, $Property) }
    function Add-CIPPAzDataTableEntity { param($Context, $Entity, [switch]$Force) }
    function Get-CIPPPartnerTenant { param($PartnerTenantId) }
    function New-GraphGetRequest { param($uri, $tenantid, $NoAuthCheck, $AsApp, [switch]$ComplexFilter) }
    function Get-GraphToken { param($tenantid, $scope, $returnRefresh, $SkipCache) }
    function Read-JwtAccessDetails { param($Token) }
    function Test-CIPPGDAPGroupMappings { param($RoleMappings, $Headers) }
    function Write-LogMessage { param($headers, $API, $tenant, $message, $Sev, $LogData) }
    function Get-CippException { param($Exception) @{ NormalizedError = $Exception.Exception.Message } }

    $script:RecommendedRoles = [ordered]@{
        'Application Administrator'               = '9b895d92-2cd3-44c7-9d02-a6ac2d5ea5c3'
        'User Administrator'                      = 'fe930be7-5e62-47db-91af-98c3a49a38b1'
        'Intune Administrator'                    = '3a2c62db-5318-420d-8d74-23affee5d9d5'
        'Exchange Administrator'                  = '29232cdf-9323-42fd-ade2-1d097af3e4de'
        'Security Administrator'                  = '194ae4cb-b126-40b2-bd5b-6091b380977d'
        'Cloud App Security Administrator'        = '892c5842-a9a6-463a-8041-72aa08ca3cf6'
        'Cloud Device Administrator'              = '7698a772-787b-4ac8-901f-60d6b08affd2'
        'Teams Administrator'                     = '69091246-20e8-4a56-aa4d-066075b2a7a8'
        'SharePoint Administrator'                = 'f28a1f50-f6e7-4571-818b-6a12f2af6b6c'
        'Authentication Policy Administrator'     = '0526716b-113d-4c15-b2c8-68e3c22b9f80'
        'Privileged Role Administrator'           = 'e8611ab8-c189-46e8-94e1-60213ab1f814'
        'Privileged Authentication Administrator' = '7be44c8a-adaf-4e2a-84d6-ab2649e08a13'
        'Billing Administrator'                   = 'b0f54661-2d74-4c50-afa3-1ec803f12efe'
        'Global Reader'                           = 'f2ef992c-3afb-46b9-b7cf-a126ee74c451'
        'Domain Name Administrator'               = '8329153b-31d0-4727-b945-745eb3bc5f31'
    }

    function New-TestGroup { param($Id, $Name, [bool]$RoleAssignable) [PSCustomObject]@{ id = $Id; displayName = $Name; isAssignableToRole = $RoleAssignable } }
    function New-TestMapping {
        param($Role, $GroupId, $GroupName, $PartnerTenantId)
        [PSCustomObject]@{ RoleName = $Role; GroupName = $GroupName; GroupId = $GroupId; roleDefinitionId = $script:RecommendedRoles[$Role]; partnerTenantId = $PartnerTenantId }
    }
    function Get-MembershipIssue { param($Result) @($Result.GDAPIssues | Where-Object { $_.Issue -match 'is not assigned to the SAM user' }) }
    function Get-CountIssue { param($Result) @($Result.GDAPIssues | Where-Object { $_.Issue -match 'We only found' }) }
}

Describe 'Test-CIPPGDAPRelationships recommended group membership' {
    BeforeEach {
        $script:PreviousTenantId = $env:TenantID
        $env:TenantID = 'primary-partner'

        $script:AdminAgents = New-TestGroup 'admin-agents' 'AdminAgents'
        $script:RenamedMappings = @(foreach ($Role in $script:RecommendedRoles.Keys) { New-TestMapping $Role "renamed-$Role" "Contoso $Role" 'primary-partner' })
        $script:RenamedGroups = @(foreach ($Role in $script:RecommendedRoles.Keys) { New-TestGroup "renamed-$Role" "Contoso $Role" })
        $script:DefaultGroups = @(foreach ($Role in $script:RecommendedRoles.Keys) { New-TestGroup "default-$Role" "M365 GDAP $Role" })

        $script:Mappings = @()
        $script:PartnerGroups = @()
        $script:Memberships = @($script:AdminAgents)
        $script:NestedMemberships = @()

        Mock Get-CIPPTable { @{ Context = $TableName } }
        Mock Get-CIPPAzDataTableEntity { if ($Context -eq 'GDAPRoles') { $script:Mappings } }
        Mock Add-CIPPAzDataTableEntity { }
        Mock Get-CIPPPartnerTenant { [PSCustomObject]@{ displayName = 'Second Partner' } }
        Mock Write-LogMessage { }
        Mock Get-GraphToken { @{ access_token = 'token' } }
        Mock Read-JwtAccessDetails { @{ Scope = @('user_impersonation') } }
        Mock Test-CIPPGDAPGroupMappings { [PSCustomObject]@{ Results = @() } }
        Mock New-GraphGetRequest {
            switch -Wildcard ($uri) {
                '*/delegatedAdminRelationships*' { return }
                '*/me/memberOf*' { return $script:Memberships }
                '*/me`?*' { return [PSCustomObject]@{ UserPrincipalName = 'cipp@contoso.com' } }
                '*/groups/*/memberOf*' { return $script:NestedMemberships }
                '*/groups`?*' { return $script:PartnerGroups | Where-Object { $_.displayName -like 'M365 GDAP*' } }
                default { throw "Unexpected Graph request: $uri" }
            }
        }
    }

    AfterEach { $env:TenantID = $script:PreviousTenantId }

    It 'passes when every recommended role is mapped to a renamed group the service account is in' {
        $script:Mappings = $script:RenamedMappings
        $script:PartnerGroups = $script:RenamedGroups
        $script:Memberships = @($script:AdminAgents) + $script:RenamedGroups

        $Result = Test-CIPPGDAPRelationships

        $Result.GDAPIssues | Should -BeNullOrEmpty
        $Result.MissingGroups | Should -BeNullOrEmpty
        $Result.CIPPGroupCount | Should -Be 15
    }

    It 'names the mapped group and the role when the service account is missing from one mapped group' {
        $script:Mappings = $script:RenamedMappings
        $script:PartnerGroups = $script:RenamedGroups
        $script:Memberships = @($script:AdminAgents) + @($script:RenamedGroups | Where-Object { $_.displayName -ne 'Contoso Exchange Administrator' })

        $Result = Test-CIPPGDAPRelationships

        @($Result.MissingGroups).Count | Should -Be 1
        $Result.MissingGroups[0].Name | Should -Be 'Contoso Exchange Administrator'
        $Result.MissingGroups[0].Type | Should -Be 'SAM User Membership'
        $Issues = Get-MembershipIssue $Result
        $Issues.Count | Should -Be 1
        $Issues[0].Type | Should -Be 'Warning'
        $Issues[0].Issue | Should -Match 'Contoso Exchange Administrator'
        $Issues[0].Issue | Should -Match 'the Exchange Administrator role'
    }

    It 'ignores mappings that belong to another partner tenant' {
        $script:Mappings = @(foreach ($Mapping in $script:RenamedMappings) { $Mapping.partnerTenantId = 'second-partner'; $Mapping })
        $script:PartnerGroups = $script:DefaultGroups
        $script:Memberships = @($script:AdminAgents) + $script:DefaultGroups

        $Result = Test-CIPPGDAPRelationships -PartnerTenantId 'primary-partner'

        $Result.MissingGroups | Should -BeNullOrEmpty
    }

    It 'counts mappings without a partner tenant for the primary partner only' {
        $script:Mappings = @(foreach ($Mapping in $script:RenamedMappings) { $Mapping.partnerTenantId = $null; $Mapping })
        $script:Memberships = @($script:AdminAgents) + $script:RenamedGroups

        (Test-CIPPGDAPRelationships -PartnerTenantId 'primary-partner').MissingGroups | Should -BeNullOrEmpty
        @((Test-CIPPGDAPRelationships -PartnerTenantId 'second-partner').MissingGroups).Count | Should -Be 15
    }

    It 'checks an additional partner against its own mappings' {
        $script:Mappings = @(foreach ($Mapping in $script:RenamedMappings) { $Mapping.partnerTenantId = 'second-partner'; $Mapping })
        $script:Memberships = @($script:AdminAgents) + $script:RenamedGroups

        (Test-CIPPGDAPRelationships -PartnerTenantId 'second-partner').MissingGroups | Should -BeNullOrEmpty
    }

    It 'passes on <Suffix> default group names when no roles are mapped' -ForEach @(
        @{ Suffix = 'plain'; Append = '' }
        @{ Suffix = 'suffixed'; Append = ' - Team A' }
    ) {
        $script:PartnerGroups = @(foreach ($Group in $script:DefaultGroups) { New-TestGroup $Group.id "$($Group.displayName)$Append" })
        $script:Memberships = @($script:AdminAgents) + $script:PartnerGroups

        $Result = Test-CIPPGDAPRelationships

        $Result.GDAPIssues | Should -BeNullOrEmpty
        $Result.MissingGroups | Should -BeNullOrEmpty
        $Result.CIPPGroupCount | Should -Be 15
    }

    It 'passes when some roles are mapped to renamed groups and the rest use default groups' {
        $script:Mappings = $script:RenamedMappings[0..4]
        $script:PartnerGroups = $script:RenamedGroups[0..4] + $script:DefaultGroups[5..14]
        $script:Memberships = @($script:AdminAgents) + $script:PartnerGroups

        $Result = Test-CIPPGDAPRelationships

        $Result.GDAPIssues | Should -BeNullOrEmpty
        $Result.CIPPGroupCount | Should -Be 15
    }

    It 'accepts membership of any one of several groups mapped to a role' {
        $script:Mappings = $script:RenamedMappings + @(New-TestMapping 'User Administrator' 'helpdesk' 'Contoso Helpdesk' 'primary-partner')
        $script:Memberships = @($script:AdminAgents) + $script:RenamedGroups

        (Test-CIPPGDAPRelationships).MissingGroups | Should -BeNullOrEmpty
    }

    It 'offers either group when the service account is in none of the groups mapped to a role' {
        $script:Mappings = $script:RenamedMappings + @(New-TestMapping 'User Administrator' 'helpdesk' 'Contoso Helpdesk' 'primary-partner')
        $script:Memberships = @($script:AdminAgents) + @($script:RenamedGroups | Where-Object { $_.displayName -ne 'Contoso User Administrator' })

        (Test-CIPPGDAPRelationships).MissingGroups.Name | Should -Be 'Contoso User Administrator or Contoso Helpdesk'
    }

    It 'reports a mapped role when the service account is only in the unmapped default group' {
        $script:Mappings = @($script:RenamedMappings[0])
        $script:PartnerGroups = $script:DefaultGroups
        $script:Memberships = @($script:AdminAgents) + $script:DefaultGroups

        (Test-CIPPGDAPRelationships).MissingGroups.Name | Should -Be 'Contoso Application Administrator'
    }

    It 'reports a role with no mapping and no default group' {
        $script:PartnerGroups = @($script:DefaultGroups | Where-Object { $_.displayName -ne 'M365 GDAP Global Reader' })
        $script:Memberships = @($script:AdminAgents) + $script:PartnerGroups

        $Result = Test-CIPPGDAPRelationships

        $Result.MissingGroups.Name | Should -Be 'M365 GDAP Global Reader'
        (Get-CountIssue $Result).Issue | Should -Match 'We only found 14 of the 15'
    }

    It 'accepts membership through a role-assignable group' {
        $script:Mappings = $script:RenamedMappings
        $script:Memberships = @($script:AdminAgents, (New-TestGroup 'parent' 'CIPP Service Accounts' $true))
        $script:NestedMemberships = $script:RenamedGroups

        (Test-CIPPGDAPRelationships).MissingGroups | Should -BeNullOrEmpty
    }

    It 'still reports a missing AdminAgents membership as an error' {
        $script:Mappings = $script:RenamedMappings
        $script:Memberships = $script:RenamedGroups

        $Result = Test-CIPPGDAPRelationships

        $Result.MissingGroups.Name | Should -Be 'AdminAgents'
        (Get-MembershipIssue $Result).Type | Should -Be 'Error'
    }

    It 'reports every recommended role when AdminAgents is the only membership' {
        $Result = Test-CIPPGDAPRelationships

        @($Result.MissingGroups).Count | Should -Be 15
        @($Result.Memberships).displayName | Should -Be 'AdminAgents'
        (Get-CountIssue $Result).Issue | Should -Match 'We only found 0 of the 15'
    }
}
