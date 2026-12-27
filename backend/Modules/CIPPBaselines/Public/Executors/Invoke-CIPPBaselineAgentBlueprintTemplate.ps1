function Invoke-CIPPBaselineAgentBlueprintTemplate {
    <#
    .SYNOPSIS
        AgentBlueprintTemplate executor: creates the agent blueprint and its service principal, or updates the one with its name.
    .DESCRIPTION
        Reads the tenant's blueprints live first, so a blueprint newer than the cache is not created twice. Permissions
        are only added; what agents inherit is set to exactly the template's permissions.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        $Remediate,
        $TenantFilter,
        $Current
    )

    $Template = $Current.templateBody
    if (-not $Template) { return }
    $Name = "$($Template.displayName)".Trim()
    $Graph = 'https://graph.microsoft.com/beta'

    $Existing = @(foreach ($Blueprint in New-GraphGetRequest -uri "$Graph/applications/microsoft.graph.agentIdentityBlueprint?`$select=id,appId,displayName,description&`$top=100" -tenantid $TenantFilter -AsApp $true) { if ($Blueprint.displayName -eq $Name) { $Blueprint } })
    if ($Existing.Count -gt 1) { throw "$($Existing.Count) agent blueprints are named '$Name'" }

    $Writes = [System.Collections.Generic.List[object]]::new()
    $Created = $Existing.Count -eq 0
    if ($Created) {
        $Body = @{ displayName = $Name; 'sponsors@odata.bind' = @(foreach ($Id in $Current.sponsorIds) { "$Graph/directoryObjects/$Id" }) }
        if ("$($Template.description)") { $Body.description = "$($Template.description)" }
        $Blueprint = New-GraphPOSTRequest -uri "$Graph/applications/microsoft.graph.agentIdentityBlueprint" -tenantid $TenantFilter -AsApp $true -type POST -body (ConvertTo-Json -InputObject $Body -Compress)
        $Path = "$Graph/applications/$($Blueprint.id)/microsoft.graph.agentIdentityBlueprint"
        $Principals = @()
    } else {
        $Blueprint = $Existing[0]
        $Path = "$Graph/applications/$($Blueprint.id)/microsoft.graph.agentIdentityBlueprint"
        $Principals = @(New-GraphGetRequest -uri "$Graph/servicePrincipals?`$filter=appId eq '$($Blueprint.appId)'&`$select=id" -tenantid $TenantFilter -AsApp $true)
        if ("$($Template.description)" -and "$($Template.description)" -ne "$($Blueprint.description)") {
            $Writes.Add(@{ Type = 'PATCH'; Uri = $Path; Body = @{ description = "$($Template.description)" } })
        }
        $Present = @(foreach ($Sponsor in New-GraphGetRequest -uri "$Path/sponsors?`$select=id" -tenantid $TenantFilter -AsApp $true) { [string]$Sponsor.id })
        foreach ($Id in $Current.sponsorIds) {
            if ($Id -notin $Present) { $Writes.Add(@{ Type = 'POST'; Uri = "$Path/sponsors/`$ref"; Body = @{ '@odata.id' = "$Graph/directoryObjects/$Id" } }) }
        }
    }

    if ($Principals.Count -eq 0) {
        $Writes.Add(@{ Type = 'POST'; Uri = "$Graph/servicePrincipals/microsoft.graph.agentIdentityBlueprintPrincipal"; Body = @{ appId = $Blueprint.appId } })
    }

    # Add-CIPPDelegatedPermission replaces an API's scopes, so the ones already granted go along.
    $Granted = @{}
    if ($Principals.Count -gt 0) {
        foreach ($Grant in New-GraphGetRequest -uri "$Graph/servicePrincipals/$($Principals[0].id)/oauth2PermissionGrants" -tenantid $TenantFilter -AsApp $true) {
            if ($Grant.consentType -ne 'AllPrincipals') { continue }
            $Api = New-GraphGetRequest -uri "$Graph/servicePrincipals/$($Grant.resourceId)?`$select=appId" -tenantid $TenantFilter -AsApp $true
            $Granted[[string]$Api.appId] = @($Granted[[string]$Api.appId]; "$($Grant.scope)".Split([char[]]' ', [System.StringSplitOptions]::RemoveEmptyEntries))
        }
    }
    $Roles = @(foreach ($Api in $Template.permissions.PSObject.Properties) {
            if (@($Api.Value.applicationPermissions).Count -gt 0) { @{ resourceAppId = $Api.Name; resourceAccess = @(foreach ($Permission in $Api.Value.applicationPermissions) { @{ id = $Permission.id; type = 'Role' } }) } }
        })
    $Scopes = @(foreach ($Api in $Template.permissions.PSObject.Properties) {
            if (@($Api.Value.delegatedPermissions).Count -gt 0) { @{ resourceAppId = $Api.Name; resourceAccess = @(foreach ($Scope in @($Granted[$Api.Name]; $Api.Value.delegatedPermissions.value)) { if ($Scope) { @{ id = $Scope; type = 'Scope' } } }) } }
        })
    $Access = @{ ApplicationId = $Blueprint.appId; TenantFilter = $TenantFilter }
    if ($Roles.Count -gt 0) { $Writes.Add(@{ Type = 'Roles' }) }
    if ($Scopes.Count -gt 0) { $Writes.Add(@{ Type = 'Scopes' }) }

    foreach ($Write in $Writes) {
        for ($Attempt = 1; ; $Attempt++) {
            try {
                $Results = switch ($Write.Type) {
                    'Roles' { Add-CIPPApplicationPermission @Access -RequiredResourceAccess $Roles }
                    'Scopes' { Add-CIPPDelegatedPermission @Access -RequiredResourceAccess $Scopes -NoTranslateRequired $true }
                    default { $null = New-GraphPOSTRequest -uri $Write.Uri -tenantid $TenantFilter -AsApp $true -type $Write.Type -body (ConvertTo-Json -InputObject $Write.Body -Depth 5 -Compress) }
                }
                $Failures = @(foreach ($Result in $Results) { if ("$Result" -like 'Failed to*') { $Result } })
                if ($Failures.Count -gt 0) { throw ($Failures -join ' ') }
                break
            } catch {
                # A new blueprint takes a few seconds to reach every Graph replica.
                if (-not $Created -or $Attempt -ge 6) { throw }
                Start-Sleep -Seconds 5
            }
        }
    }

    # Graph saves these entries as one value and accepts a write based on an old copy, dropping the entry before it.
    # So each one is confirmed before the next is written.
    $Wanted = [ordered]@{}
    foreach ($Entry in $Current.inheritable) {
        $Wanted[[string]$Entry.resourceAppId] = @{
            Key  = "$($Entry.kind)|$(@($Entry.kind -eq 'enumerated' ? $Entry.scopes : $null) | Sort-Object)|$($Entry.roleKind)|$(@($Entry.roleKind -eq 'enumerated' ? $Entry.roleIds : $null) | Sort-Object)"
            Body = @{
                inheritableScopes = switch ("$($Entry.kind)") {
                    'allAllowed' { @{ '@odata.type' = 'microsoft.graph.allAllowedScopes' } }
                    'enumerated' { @{ '@odata.type' = 'microsoft.graph.enumeratedScopes'; scopes = @($Entry.scopes) } }
                    default { @{ '@odata.type' = 'microsoft.graph.noScopes' } }
                }
                inheritableRoles  = switch ("$($Entry.roleKind)") {
                    'allAllowed' { @{ '@odata.type' = 'microsoft.graph.allAllowedRoles' } }
                    'enumerated' { @{ '@odata.type' = 'microsoft.graph.enumeratedRoles'; appRoleIds = @($Entry.roleIds) } }
                    default { @{ '@odata.type' = 'microsoft.graph.noRoles' } }
                }
            }
        }
    }
    for ($Attempt = 1; $Wanted.PSBase.Count -gt 0; $Attempt++) {
        $Pending = $null
        try {
            $Live = @{}
            foreach ($Entry in New-GraphGetRequest -uri "$Path/inheritablePermissions" -tenantid $TenantFilter -AsApp $true) {
                $Live[[string]$Entry.resourceAppId] = "$($Entry.inheritableScopes.kind ?? 'none')|$(@($Entry.inheritableScopes.scopes) | Sort-Object)|$($Entry.inheritableRoles.kind ?? 'none')|$(@($Entry.inheritableRoles.appRoleIds) | Sort-Object)"
            }
            foreach ($AppId in $Wanted.PSBase.Keys) { if (($Live[$AppId] ?? 'none||none|') -ne $Wanted[$AppId].Key) { $Pending = $AppId; break } }
            if (-not $Pending) { break }
            $Write = $Live.ContainsKey($Pending) ? @{ type = 'PATCH'; uri = "$Path/inheritablePermissions/$Pending" } : @{ type = 'POST'; uri = "$Path/inheritablePermissions" }
            if ($Write.type -eq 'POST') { $Wanted[$Pending].Body.resourceAppId = $Pending } else { $Wanted[$Pending].Body.Remove('resourceAppId') }
            $null = New-GraphPOSTRequest @Write -tenantid $TenantFilter -AsApp $true -body (ConvertTo-Json -InputObject $Wanted[$Pending].Body -Depth 5 -Compress)
        } catch {
            if ($_.Exception.Message -notmatch 'does not exist|already exists') { throw }
        }
        if ($Attempt -ge 5 + 4 * $Wanted.PSBase.Count) { throw "Microsoft did not save which permissions agents inherit from $Name" }
        Start-Sleep -Seconds 5
    }
    Write-LogMessage -API 'Baselines' -tenant $TenantFilter -message "$($Created ? 'Created' : 'Updated') agent blueprint $Name" -sev Info
}
