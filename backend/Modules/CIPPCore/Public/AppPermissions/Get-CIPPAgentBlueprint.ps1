function Get-CIPPAgentBlueprint {
    <#
    .SYNOPSIS
        Reads a tenant's Entra agent identity blueprints from Graph
    .DESCRIPTION
        Returns one object per blueprint with its sponsors, owners, credentials, the permissions granted to it, the
        permissions its agents inherit, and its agents. A blueprint registered in another tenant exists here only
        as a service principal: it is returned with registeredHere false and no credentials or inherited permissions.
        Any failed read throws, so a partial answer is never taken for a missing sponsor or permission.
    .PARAMETER TenantFilter
        The tenant to read
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$TenantFilter
    )

    $Read = {
        param($Requests)
        $Responses = @{}
        foreach ($Response in New-GraphBulkRequest -tenantid $TenantFilter -Requests @($Requests) -asapp $true) {
            if ([int]$Response.status -ge 300) { throw "Could not read agent blueprints ($($Response.id.Split('|')[0])): $($Response.body.error.message)" }
            $Responses[[string]$Response.id] = $Response.body
        }
        $Responses
    }

    $Lists = & $Read @(
        @{ id = 'blueprints'; method = 'GET'; url = 'applications/microsoft.graph.agentIdentityBlueprint?$select=id,appId,displayName,description,createdDateTime,createdByAppId,disabledByMicrosoftStatus,passwordCredentials,keyCredentials&$top=100' }
        @{ id = 'principals'; method = 'GET'; url = 'servicePrincipals/microsoft.graph.agentIdentityBlueprintPrincipal?$select=id,appId,displayName,accountEnabled,appOwnerOrganizationId,publisherName,createdDateTime,createdByAppId,disabledByMicrosoftStatus&$top=100' }
        @{ id = 'agents'; method = 'GET'; url = 'servicePrincipals/microsoft.graph.agentIdentity?$select=id,appId,displayName,accountEnabled,agentIdentityBlueprintId&$top=100' }
    )

    $Blueprints = [ordered]@{}
    foreach ($App in $Lists['blueprints'].value) { $Blueprints[[string]$App.appId] = @{ App = $App; Principal = $null; Agents = [System.Collections.Generic.List[object]]::new() } }
    foreach ($Principal in $Lists['principals'].value) {
        $AppId = [string]$Principal.appId
        if (-not $Blueprints.Contains($AppId)) { $Blueprints[$AppId] = @{ App = $null; Principal = $null; Agents = [System.Collections.Generic.List[object]]::new() } }
        $Blueprints[$AppId].Principal = $Principal
    }
    if ($Blueprints.PSBase.Count -eq 0) { return }
    foreach ($Agent in $Lists['agents'].value) {
        $Parent = $Blueprints[[string]$Agent.agentIdentityBlueprintId]
        if ($Parent) { $Parent.Agents.Add([PSCustomObject]@{ id = $Agent.id; appId = $Agent.appId; displayName = $Agent.displayName; accountEnabled = $Agent.accountEnabled }) }
    }

    $Requests = foreach ($AppId in $Blueprints.PSBase.Keys) {
        $App = $Blueprints[$AppId].App
        $Principal = $Blueprints[$AppId].Principal
        $Path = if ($App) { "applications/$($App.id)" } else { "servicePrincipals/$($Principal.id)" }
        $Type = if ($App) { 'agentIdentityBlueprint' } else { 'agentIdentityBlueprintPrincipal' }
        @{ id = "sponsors|$AppId"; method = 'GET'; url = "$Path/microsoft.graph.$Type/sponsors?`$select=id,displayName,userPrincipalName" }
        @{ id = "owners|$AppId"; method = 'GET'; url = "$Path/owners?`$select=id,displayName,userPrincipalName" }
        if ($App) {
            @{ id = "inheritable|$AppId"; method = 'GET'; url = "$Path/microsoft.graph.agentIdentityBlueprint/inheritablePermissions" }
            @{ id = "federated|$AppId"; method = 'GET'; url = "$Path/federatedIdentityCredentials?`$select=id,name,issuer,subject" }
        }
        if ($Principal) {
            @{ id = "roles|$AppId"; method = 'GET'; url = "servicePrincipals/$($Principal.id)/appRoleAssignments" }
            @{ id = "grants|$AppId"; method = 'GET'; url = "servicePrincipals/$($Principal.id)/oauth2PermissionGrants" }
        }
    }
    $Details = & $Read $Requests

    # The APIs the permissions belong to, to turn role ids into names.
    $ResourceIds = [System.Collections.Generic.HashSet[string]]::new()
    foreach ($AppId in $Blueprints.PSBase.Keys) {
        foreach ($Row in @($Details["roles|$AppId"].value; $Details["grants|$AppId"].value)) { if ($Row.resourceId) { [void]$ResourceIds.Add([string]$Row.resourceId) } }
    }
    $Resources = if ($ResourceIds.Count -gt 0) {
        & $Read @(foreach ($Id in $ResourceIds) { @{ id = $Id; method = 'GET'; url = "servicePrincipals/$Id`?`$select=id,appId,displayName,appRoles,publishedPermissionScopes" } })
    } else { @{} }
    $Catalog = Get-CIPPRiskyPermissionCatalog

    foreach ($AppId in $Blueprints.PSBase.Keys) {
        $App = $Blueprints[$AppId].App
        $Principal = $Blueprints[$AppId].Principal
        $Source = $App ?? $Principal

        $Permissions = @(
            foreach ($Assignment in $Details["roles|$AppId"].value) {
                $Resource = $Resources[[string]$Assignment.resourceId]
                $Name = $null
                foreach ($Role in $Resource.appRoles) { if ($Role.id -eq $Assignment.appRoleId) { $Name = $Role.value; break } }
                $Entry = $null
                [void]$Catalog.Application.TryGetValue("$($Catalog.ApiByAppId["$($Resource.appId)"])|$($Assignment.appRoleId)", [ref]$Entry)
                [PSCustomObject]@{ api = $Assignment.resourceDisplayName; name = $Name ?? $Assignment.appRoleId; type = 'Application'; impact = $Entry.impact; appId = $Resource.appId; id = $Assignment.appRoleId; consentType = 'AllPrincipals' }
            }
            foreach ($Grant in $Details["grants|$AppId"].value) {
                $Resource = $Resources[[string]$Grant.resourceId]
                foreach ($Scope in ([string]$Grant.scope).Split([char[]]' ', [System.StringSplitOptions]::RemoveEmptyEntries)) {
                    $ScopeId = $Scope
                    foreach ($Published in $Resource.publishedPermissionScopes) { if ($Published.value -eq $Scope) { $ScopeId = $Published.id; break } }
                    $Entry = $null
                    [void]$Catalog.Delegated.TryGetValue("$($Catalog.ApiByAppId["$($Resource.appId)"])|$Scope", [ref]$Entry)
                    [PSCustomObject]@{ api = $Resource.displayName; name = $Scope; type = 'Delegated'; impact = $Entry.impact; appId = $Resource.appId; id = $ScopeId; consentType = $Grant.consentType }
                }
            }
        )

        [PSCustomObject]@{
            id                        = $Source.id
            appId                     = $AppId
            displayName               = $Source.displayName
            description               = $App.description
            registeredHere            = $null -ne $App
            publisherName             = $Principal.publisherName
            appOwnerOrganizationId    = $Principal.appOwnerOrganizationId
            principalId               = $Principal.id
            accountEnabled            = $Principal.accountEnabled
            disabledByMicrosoftStatus = $Source.disabledByMicrosoftStatus
            createdDateTime           = $Source.createdDateTime
            createdByAppId            = $Source.createdByAppId
            sponsors                  = @(foreach ($Sponsor in $Details["sponsors|$AppId"].value) { [PSCustomObject]@{ id = $Sponsor.id; displayName = $Sponsor.displayName; userPrincipalName = $Sponsor.userPrincipalName } })
            owners                    = @(foreach ($Owner in $Details["owners|$AppId"].value) { [PSCustomObject]@{ id = $Owner.id; displayName = $Owner.displayName; userPrincipalName = $Owner.userPrincipalName } })
            agents                    = $Blueprints[$AppId].Agents.ToArray()
            permissions               = $Permissions
            inheritablePermissions    = @(foreach ($Item in $Details["inheritable|$AppId"].value) { [PSCustomObject]@{ resourceAppId = $Item.resourceAppId; kind = $Item.inheritableScopes.kind ?? 'none'; scopes = @(foreach ($Scope in $Item.inheritableScopes.scopes) { $Scope }); roleKind = $Item.inheritableRoles.kind ?? 'none'; roleIds = @(foreach ($RoleId in $Item.inheritableRoles.appRoleIds) { $RoleId }) } })
            passwordCredentials       = @(foreach ($Secret in $App.passwordCredentials) { [PSCustomObject]@{ keyId = $Secret.keyId; displayName = $Secret.displayName; startDateTime = $Secret.startDateTime; endDateTime = $Secret.endDateTime } })
            keyCredentials            = @(foreach ($Key in $App.keyCredentials) { [PSCustomObject]@{ keyId = $Key.keyId; displayName = $Key.displayName; startDateTime = $Key.startDateTime; endDateTime = $Key.endDateTime } })
            federatedCredentials      = @(foreach ($Item in $Details["federated|$AppId"].value) { [PSCustomObject]@{ id = $Item.id; name = $Item.name; issuer = $Item.issuer; subject = $Item.subject } })
        }
    }
}
