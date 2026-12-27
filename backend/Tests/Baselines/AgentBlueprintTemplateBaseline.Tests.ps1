BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    Add-Type -Path (Join-Path $RepoRoot 'Shared/CIPPSharp/bin/CIPPSharp.dll') -ErrorAction SilentlyContinue

    function Get-CippTable { param($tablename) @{ TableName = $tablename } }
    function ConvertTo-CIPPODataFilterValue { param($Value) "$Value" }
    function Get-CIPPAzDataTableEntity { param($TableName, $Filter) }
    function Get-CIPPTextReplacement { param($TenantFilter, $Text, [switch]$EscapeForJson) $Text }
    function Get-CIPPBaselineCacheRows { param($TenantFilter, $Type) }
    function Test-CIPPBaselineCacheCollected { param($TenantFilter, $Type) }
    function Resolve-CIPPBaselineDirectoryReference { param($TenantFilter, $Kind, $Reference) }
    function New-GraphGetRequest { param($uri, $tenantid, $AsApp) }
    function New-GraphPOSTRequest { param($uri, $tenantid, $AsApp, $type, $body) }
    function Write-LogMessage { param($API, $tenant, $message, $sev) }
    function Get-CIPPRiskyPermissionCatalog { }
    function Add-CIPPApplicationPermission { param($RequiredResourceAccess, $ApplicationId, $TenantFilter) }
    function Add-CIPPDelegatedPermission { param($RequiredResourceAccess, $ApplicationId, $NoTranslateRequired, $TenantFilter) }
    . (Join-Path $RepoRoot 'Modules/CIPPBaselines/Public/PrepareHooks/Get-CIPPBaselineAgentBlueprintTemplateState.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPBaselines/Public/Executors/Invoke-CIPPBaselineAgentBlueprintTemplate.ps1')

    $script:Tenant = 'contoso.onmicrosoft.com'
    $script:GraphAppId = '00000003-0000-0000-c000-000000000000'
    $script:Item = [pscustomobject]@{ Variables = [pscustomobject]@{ agentBlueprintTemplate = [pscustomobject]@{ label = 'Support'; value = 'tpl-1' } } }
    function Get-State { Get-CIPPBaselineAgentBlueprintTemplateState -Item $script:Item -TenantFilter $script:Tenant }
    $script:Permissions = '{"' + $script:GraphAppId + '":{"applicationPermissions":[{"id":"role-1","value":"User.Read.All"}],"delegatedPermissions":[{"id":"s2","value":"Mail.Read"},{"id":"s1","value":"User.Read"}]}}'
    $script:SavedPermissions = $script:Permissions
    function New-Blueprint($Changes = @{}) {
        $Row = @{
            id = 'bp-1'; appId = 'bp-1'; displayName = 'Support'; description = 'Support agents'; registeredHere = $true; principalId = 'sp-1'; accountEnabled = $true
            sponsors = @([pscustomobject]@{ id = 'u-1' }, [pscustomobject]@{ id = 'u-extra' })
            permissions = @(
                [pscustomobject]@{ appId = $script:GraphAppId; type = 'Application'; id = 'role-1'; name = 'User.Read.All'; consentType = 'AllPrincipals' }
                [pscustomobject]@{ appId = $script:GraphAppId; type = 'Delegated'; id = 's1'; name = 'User.Read'; consentType = 'AllPrincipals' }
                [pscustomobject]@{ appId = $script:GraphAppId; type = 'Delegated'; id = 's2'; name = 'Mail.Read'; consentType = 'AllPrincipals' }
                [pscustomobject]@{ appId = 'other'; type = 'Delegated'; id = 's3'; name = 'Extra'; consentType = 'AllPrincipals' }
            )
            inheritablePermissions = @([pscustomobject]@{ resourceAppId = $script:GraphAppId; kind = 'enumerated'; scopes = @('User.Read', 'Mail.Read'); roleKind = 'enumerated'; roleIds = @('role-1') })
        }
        foreach ($Key in $Changes.Keys) { $Row[$Key] = $Changes[$Key] }
        [pscustomobject]$Row
    }
}

Describe 'Get-CIPPBaselineAgentBlueprintTemplateState' {
    BeforeEach {
        $script:Rows = @(New-Blueprint)
        $script:Users = @{ 'admin@contoso.com' = @([pscustomobject]@{ id = 'u-1' }) }
        $script:Groups = @{}
        Mock Get-CIPPRiskyPermissionCatalog { [pscustomobject]@{ ApiByAppId = @{ '00000003-0000-0000-c000-000000000000' = 'Microsoft Graph' } } }
        Mock Get-CIPPAzDataTableEntity { [pscustomobject]@{ JSON = '{"displayName":"Support","description":"Support agents","sponsors":["admin@contoso.com"],"permissions":' + $script:Permissions + '}' } }
        Mock Get-CIPPBaselineCacheRows { $script:Rows }
        Mock Test-CIPPBaselineCacheCollected { $true }
        Mock Resolve-CIPPBaselineDirectoryReference {
            $Source = $Kind -eq 'User' ? $script:Users : $script:Groups
            @{ Matches = $Source; Failed = @{}; Missing = @($Reference | Where-Object { -not $Source.ContainsKey($_) }); Reason = '' }
        }
    }

    It 'is compliant whatever the scope order, extra sponsors, extra permissions or enabled state' {
        $script:Rows = @(New-Blueprint @{ accountEnabled = $false })
        $State = Get-State
        foreach ($Key in $State.Expected.PSObject.Properties.Name) { "$($State.Current.$Key)" | Should -Be "$($State.Expected.$Key)" -Because $Key }
        $State.Expected.PSObject.Properties.Name | Should -Be @('deployed', 'servicePrincipal', 'description', 'missingSponsors', 'missingPermissions', 'agentsInherit')
    }

    It 'reports drift on <Field>' -ForEach @(
        @{ Field = 'servicePrincipal'; Changes = @{ principalId = $null }; Value = $false }
        @{ Field = 'description'; Changes = @{ description = 'Other' }; Value = 'Other' }
        @{ Field = 'missingSponsors'; Changes = @{ sponsors = @() }; Value = 'admin@contoso.com' }
        @{ Field = 'agentsInherit'; Changes = @{ inheritablePermissions = @() }; Value = 'nothing' }
        @{ Field = 'missingPermissions'; Changes = @{ permissions = @() }; Value = 'Microsoft Graph User.Read.All (Application) Microsoft Graph Mail.Read (Delegated) Microsoft Graph User.Read (Delegated)' }
    ) {
        $script:Rows = @(New-Blueprint $Changes)
        "$((Get-State).Current.$Field)" | Should -Be "$Value"
    }

    It 'does not count the consent of a single user as granted' {
        $Own = New-Blueprint
        $Own.permissions[1].consentType = 'Principal'
        $script:Rows = @($Own)
        (Get-State).Current.missingPermissions | Should -Be @('Microsoft Graph User.Read (Delegated)')
    }

    It 'reports agents inheriting more than the template, and closes APIs outside it' {
        $Own = New-Blueprint
        $Own.inheritablePermissions = @(
            [pscustomobject]@{ resourceAppId = $script:GraphAppId; kind = 'allAllowed'; scopes = @(); roleKind = 'enumerated'; roleIds = @('role-1', 'role-9') }
            [pscustomobject]@{ resourceAppId = 'other'; kind = 'enumerated'; scopes = @('Extra'); roleKind = 'none'; roleIds = @() }
        )
        $script:Rows = @($Own)
        $State = Get-State
        $State.Expected.agentsInherit | Should -Be 'Microsoft Graph Mail.Read (Delegated), Microsoft Graph User.Read (Delegated), Microsoft Graph User.Read.All (Application)'
        $State.Current.agentsInherit | Should -Be 'Microsoft Graph all (Delegated), Microsoft Graph role-9 (Application), Microsoft Graph User.Read.All (Application), other Extra (Delegated)'
        $Closed = $State.Current.inheritable.Where({ $_.resourceAppId -eq 'other' })[0]
        "$($Closed.kind)|$($Closed.roleKind)" | Should -Be 'none|none'
    }

    It 'expects agents to inherit nothing from a template without permissions' {
        $script:Permissions = '{}'
        try { (Get-State).Expected.agentsInherit | Should -Be 'nothing' } finally { $script:Permissions = $script:SavedPermissions }
    }

    It 'is not deployed when only a blueprint from another tenant has the name' {
        $script:Rows = @(New-Blueprint @{ registeredHere = $false })
        $State = Get-State
        $State.Current.deployed | Should -BeFalse
        $State.Current.sponsorIds | Should -Be @('u-1')
    }

    It 'falls back to a group for a sponsor that is not a user' {
        $script:Users = @{}
        $script:Groups = @{ 'admin@contoso.com' = @([pscustomobject]@{ id = 'g-1' }) }
        (Get-State).Current.sponsorIds | Should -Be @('g-1')
    }

    It 'reports No Data, never drift, when <Case>' -ForEach @(
        @{ Case = 'a sponsor is not in the tenant'; Arrange = { $script:Users = @{} }; Reason = 'was not found' }
        @{ Case = 'a sponsor is ambiguous'; Arrange = { $script:Users = @{ 'admin@contoso.com' = @([pscustomobject]@{ id = 'a' }, [pscustomobject]@{ id = 'b' }) } }; Reason = 'matches 2' }
        @{ Case = 'two blueprints share the name'; Arrange = { $script:Rows = @((New-Blueprint), (New-Blueprint)) }; Reason = '2 agent blueprints' }
        @{ Case = 'the template is gone'; Arrange = { Mock Get-CIPPAzDataTableEntity { } }; Reason = 'no longer exists' }
    ) {
        . $Arrange
        $State = Get-State
        $State.Current | Should -BeNullOrEmpty
        $State.ConfigError | Should -BeTrue
        $State.NoDataReason | Should -Match $Reason
    }

    It 'reports No Data when the cache was never collected' {
        $script:Rows = @()
        Mock Test-CIPPBaselineCacheCollected { $false }
        $State = Get-State
        $State.Current | Should -BeNullOrEmpty
        $State.ConfigError | Should -BeNullOrEmpty
    }
}

Describe 'Invoke-CIPPBaselineAgentBlueprintTemplate' {
    BeforeEach {
        $script:Live = @()
        $script:Inherited = [ordered]@{}
        $script:LoseWrites = 0
        $script:Writes = [System.Collections.Generic.List[string]]::new()
        $script:Current = [pscustomobject]@{
            sponsorIds   = @('u-1')
            inheritable  = @([pscustomobject]@{ resourceAppId = $script:GraphAppId; kind = 'enumerated'; scopes = @('User.Read'); roleKind = 'enumerated'; roleIds = @('role-1') })
            templateBody = [pscustomobject]@{ displayName = 'Support'; description = 'Support agents'; permissions = $script:Permissions | ConvertFrom-Json }
        }
        Mock Start-Sleep { }
        Mock New-GraphGetRequest {
            if ($uri -match 'agentIdentityBlueprint\?') { return $script:Live }
            if ($uri -match '/sponsors') { return [pscustomobject]@{ id = 'u-old' } }
            if ($uri -match 'inheritablePermissions') { return @($script:Inherited.PSBase.Values) }
            if ($uri -match 'oauth2PermissionGrants') { return @([pscustomobject]@{ consentType = 'AllPrincipals'; resourceId = 'graph-sp'; scope = 'Files.Read' }, [pscustomobject]@{ consentType = 'Principal'; resourceId = 'graph-sp'; scope = 'Mail.Send' }) }
            if ($uri -match 'graph-sp') { return [pscustomobject]@{ appId = $script:GraphAppId } }
            if ($uri -match 'servicePrincipals') { return [pscustomobject]@{ id = 'sp-1' } }
        }
        Mock New-GraphPOSTRequest {
            if ($uri -match 'inheritablePermissions') {
                $Saved = $body | ConvertFrom-Json
                $AppId = $Saved.resourceAppId ?? $uri.Split('/')[-1]
                foreach ($Side in $Saved.inheritableScopes, $Saved.inheritableRoles) { $Side | Add-Member kind ($Side.'@odata.type' -match 'enumerated' ? 'enumerated' : ($Side.'@odata.type' -match 'allAllowed' ? 'allAllowed' : 'none')) }
                # What Graph does when a write lands on an old copy.
                if ($script:LoseWrites-- -gt 0) { $script:Inherited.Clear() }
                $script:Inherited[$AppId] = [pscustomobject]@{ resourceAppId = $AppId; inheritableScopes = $Saved.inheritableScopes; inheritableRoles = $Saved.inheritableRoles }
            }
            $script:Writes.Add("$type $($uri -replace '^https://graph.microsoft.com/beta/', '') $body"); [pscustomobject]@{ id = 'new'; appId = 'new' } }
        Mock Add-CIPPApplicationPermission { $script:Writes.Add("ROLES $ApplicationId $($RequiredResourceAccess.resourceAccess.id -join ',')"); 'Added 1 Application permissions' }
        Mock Add-CIPPDelegatedPermission { $script:Writes.Add("SCOPES $ApplicationId $($RequiredResourceAccess.resourceAccess.id -join ',')"); 'Successfully added permissions' }
    }

    It 'creates the blueprint with its sponsors, then its service principal, grants and inheritance' {
        Invoke-CIPPBaselineAgentBlueprintTemplate -TenantFilter $script:Tenant -Current $script:Current
        $script:Writes.Count | Should -Be 5
        $script:Writes[0] | Should -Match '^POST applications/microsoft.graph.agentIdentityBlueprint \{.*directoryObjects/u-1'
        $script:Writes[1] | Should -Match '^POST servicePrincipals/microsoft.graph.agentIdentityBlueprintPrincipal \{"appId":"new"\}'
        $script:Writes[2] | Should -Be 'ROLES new role-1'
        $script:Writes[3] | Should -Be 'SCOPES new Mail.Read,User.Read'
        $script:Writes[4] | Should -Match '^POST applications/new/.*/inheritablePermissions .*'
        $script:Writes[4] | Should -Match '"appRoleIds":\["role-1"\]'
        $script:Writes[4] | Should -Match '"scopes":\["User.Read"\]'
    }

    It 'updates the live blueprint with the name instead of creating a second one' {
        $script:Live = @([pscustomobject]@{ id = 'bp-1'; appId = 'bp-1'; displayName = 'Support'; description = 'Old' })
        $script:Inherited[$script:GraphAppId] = [pscustomobject]@{ resourceAppId = $script:GraphAppId }
        Invoke-CIPPBaselineAgentBlueprintTemplate -TenantFilter $script:Tenant -Current $script:Current
        $script:Writes.Count | Should -Be 5
        $script:Writes[0] | Should -Match '^PATCH applications/bp-1/.*Support agents'
        $script:Writes[1] | Should -Match '^POST applications/bp-1/.*/sponsors/\$ref .*u-1'
        $script:Writes[4] | Should -Match "^PATCH applications/bp-1/.*/inheritablePermissions/$script:GraphAppId"
    }

    It 'writes an inheritance entry again when the next write dropped it' {
        $script:Current.inheritable = @('a', 'b', 'c' | ForEach-Object { [pscustomobject]@{ resourceAppId = $_; kind = 'allAllowed'; scopes = @(); roleKind = 'none'; roleIds = @() } })
        $script:LoseWrites = 3
        Invoke-CIPPBaselineAgentBlueprintTemplate -TenantFilter $script:Tenant -Current $script:Current
        $script:Inherited.PSBase.Keys | Sort-Object | Should -Be @('a', 'b', 'c')
    }

    It 'fails when the inheritance is never saved' {
        Mock New-GraphGetRequest { } -ParameterFilter { $uri -match 'inheritablePermissions' }
        { Invoke-CIPPBaselineAgentBlueprintTemplate -TenantFilter $script:Tenant -Current $script:Current } | Should -Throw '*did not save*'
    }

    It 'keeps the delegated permissions the tenant already granted, without a user''s own consent' {
        $script:Live = @([pscustomobject]@{ id = 'bp-1'; appId = 'bp-1'; displayName = 'Support'; description = 'Support agents' })
        Invoke-CIPPBaselineAgentBlueprintTemplate -TenantFilter $script:Tenant -Current $script:Current
        $script:Writes | Should -Contain 'SCOPES bp-1 Files.Read,Mail.Read,User.Read'
    }

    It 'fails when a permission could not be granted' {
        $script:Live = @([pscustomobject]@{ id = 'bp-1'; appId = 'bp-1'; displayName = 'Support'; description = 'Support agents' })
        Mock Add-CIPPApplicationPermission { 'Added 0 Application permissions'; 'Failed to grant role-1 to graph-sp: denied' }
        { Invoke-CIPPBaselineAgentBlueprintTemplate -TenantFilter $script:Tenant -Current $script:Current } | Should -Throw '*Failed to grant role-1*'
    }

    It 'leaves inherited permissions alone when the template does not manage them' {
        $script:Current.inheritable = @()
        Invoke-CIPPBaselineAgentBlueprintTemplate -TenantFilter $script:Tenant -Current $script:Current
        "$($script:Writes)" | Should -Not -Match 'inheritablePermissions'
    }

    It 'throws rather than choosing between two blueprints with the name' {
        $script:Live = @(1, 2 | ForEach-Object { [pscustomobject]@{ id = "bp-$_"; displayName = 'Support' } })
        { Invoke-CIPPBaselineAgentBlueprintTemplate -TenantFilter $script:Tenant -Current $script:Current } | Should -Throw '*2 agent blueprints*'
        $script:Writes.Count | Should -Be 0
    }

    It 'does not retry a failed write on an existing blueprint' {
        $script:Live = @([pscustomobject]@{ id = 'bp-1'; appId = 'bp-1'; displayName = 'Support'; description = 'Old' })
        Mock New-GraphPOSTRequest { throw 'Insufficient privileges' }
        { Invoke-CIPPBaselineAgentBlueprintTemplate -TenantFilter $script:Tenant -Current $script:Current } | Should -Throw '*Insufficient*'
        Should -Invoke New-GraphPOSTRequest -Times 1 -Exactly
    }
}

Describe 'Agent blueprint registration' {
    It 'registers the cache type for the backend, the frontend and the nightly run' {
        $Backend = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
        foreach ($Registry in 'Config/CIPPDBCacheTypes.json', '../frontend/src/data/CIPPDBCacheTypes.json') {
            (Get-Content (Join-Path $Backend $Registry) -Raw | ConvertFrom-Json).type | Should -Contain 'AgentBlueprints'
        }
        . (Join-Path $Backend 'Modules/CIPPCore/Public/Get-CIPPDBCacheSchedule.ps1')
        (Get-CIPPDBCacheSchedule).Graph.Types | Should -Contain 'AgentBlueprints'
    }
}
