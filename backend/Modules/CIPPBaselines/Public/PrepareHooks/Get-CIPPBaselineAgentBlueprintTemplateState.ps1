function Get-CIPPBaselineAgentBlueprintTemplateState {
    <#
    .SYNOPSIS
        Prepare hook for AgentBlueprintTemplate: is this instance's agent blueprint deployed as the template describes.
    .DESCRIPTION
        The blueprint is found by display name; two with that name are reported, never guessed between. Agents must
        inherit exactly the template's permissions. Sponsors and permissions added in the tenant stay, and whether
        the blueprint is enabled is not graded.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        $Item,
        $TenantFilter
    )

    $Reference = "$($Item.Variables.agentBlueprintTemplate.value ?? $Item.Variables.agentBlueprintTemplate)"
    if ([string]::IsNullOrWhiteSpace($Reference)) { return @{ Current = $null; NoDataReason = 'no agent blueprint template is selected'; ConfigError = $true } }

    $Table = Get-CippTable -tablename 'templates'
    $Entity = @(Get-CIPPAzDataTableEntity @Table -Filter "PartitionKey eq 'AgentBlueprintTemplate' and RowKey eq '$(ConvertTo-CIPPODataFilterValue -Value $Reference)'")[0]
    $Template = try { [CIPP.CippJson]::ConvertFromJson((Get-CIPPTextReplacement -TenantFilter $TenantFilter -Text $Entity.JSON -EscapeForJson), $null) } catch { $null }
    $Name = "$($Template.displayName)".Trim()
    if (-not $Name) { return @{ Current = $null; NoDataReason = "agent blueprint template $Reference no longer exists"; ConfigError = $true } }

    $Blueprints = @(Get-CIPPBaselineCacheRows -TenantFilter $TenantFilter -Type 'AgentBlueprints')
    if ($Blueprints.Count -eq 0 -and -not (Test-CIPPBaselineCacheCollected -TenantFilter $TenantFilter -Type 'AgentBlueprints')) { return @{ Current = $null } }

    # A sponsor is a user, or else a group with that name.
    $Sponsors = @($Template.sponsors)
    $Users = Resolve-CIPPBaselineDirectoryReference -TenantFilter $TenantFilter -Kind User -Reference $Sponsors
    if ($Users.Failed.Count -gt 0) { return @{ Current = $null; NoDataReason = $Users.Reason; ConfigError = $true } }
    $Groups = Resolve-CIPPBaselineDirectoryReference -TenantFilter $TenantFilter -Kind Group -Reference @($Users.Missing)
    if ($Groups.Failed.Count -gt 0) { return @{ Current = $null; NoDataReason = $Groups.Reason; ConfigError = $true } }
    $SponsorNames = [ordered]@{}
    foreach ($Sponsor in $Sponsors) {
        $Sponsor = "$Sponsor".Trim()
        $Found = @(@($Users.Matches[$Sponsor]; $Groups.Matches[$Sponsor]).Where({ $_ }))
        if ($Found.Count -ne 1) {
            $Problem = $Found.Count -eq 0 ? 'was not found in this tenant' : "matches $($Found.Count) objects in this tenant"
            return @{ Current = $null; NoDataReason = "sponsor '$Sponsor' $Problem"; ConfigError = $true }
        }
        $SponsorNames[[string]$Found[0].id] = $Sponsor
    }

    $Existing = @(foreach ($Blueprint in $Blueprints) { if ($Blueprint.registeredHere -and $Blueprint.displayName -eq $Name) { $Blueprint } })
    if ($Existing.Count -gt 1) { return @{ Current = $null; NoDataReason = "$($Existing.Count) agent blueprints in this tenant are named '$Name'"; ConfigError = $true } }

    # Agents inherit exactly the template's permissions; any other API inherits nothing.
    $ApiNames = (Get-CIPPRiskyPermissionCatalog).ApiByAppId
    $Inheritable = [ordered]@{}
    foreach ($Api in $Template.permissions.PSObject.Properties) {
        $Scopes = @(foreach ($Permission in $Api.Value.delegatedPermissions) { $Permission.value })
        $RoleIds = @(foreach ($Permission in $Api.Value.applicationPermissions) { $Permission.id })
        $Inheritable[$Api.Name] = [PSCustomObject]@{ resourceAppId = $Api.Name; kind = $Scopes.Count ? 'enumerated' : 'none'; scopes = $Scopes; roleKind = $RoleIds.Count ? 'enumerated' : 'none'; roleIds = $RoleIds }
    }

    $Expected = [ordered]@{ deployed = $true }
    $Current = [ordered]@{ deployed = $Existing.Count -eq 1 }
    if ($Existing.Count -eq 1) {
        $Blueprint = $Existing[0]
        $Expected.servicePrincipal = $true
        $Current.servicePrincipal = [bool]$Blueprint.principalId
        if ("$($Template.description)") {
            $Expected.description = "$($Template.description)"
            $Current.description = "$($Blueprint.description)"
        }
        $Present = @(foreach ($Sponsor in $Blueprint.sponsors) { [string]$Sponsor.id })
        $Expected.missingSponsors = @()
        $Current.missingSponsors = @(foreach ($Id in $SponsorNames.PSBase.Keys) { if ($Id -notin $Present) { $SponsorNames[$Id] } })
        # A user's own consent does not count as the permission being granted.
        $Granted = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        foreach ($Permission in $Blueprint.permissions) {
            if ($Permission.consentType -eq 'AllPrincipals') { [void]$Granted.Add("$($Permission.appId)|$($Permission.type)|$($Permission.type -eq 'Application' ? $Permission.id : $Permission.name)") }
        }
        $Expected.missingPermissions = @()
        $Current.missingPermissions = @(foreach ($Api in $Template.permissions.PSObject.Properties) {
                $ApiName = $ApiNames[$Api.Name] ?? $Api.Name
                foreach ($Permission in $Api.Value.applicationPermissions) { if (-not $Granted.Contains("$($Api.Name)|Application|$($Permission.id)")) { "$ApiName $($Permission.value) (Application)" } }
                foreach ($Permission in $Api.Value.delegatedPermissions) { if (-not $Granted.Contains("$($Api.Name)|Delegated|$($Permission.value)")) { "$ApiName $($Permission.value) (Delegated)" } }
            })
        $RoleNames = @{}
        foreach ($Api in $Template.permissions.PSObject.Properties) { foreach ($Permission in $Api.Value.applicationPermissions) { $RoleNames[[string]$Permission.id] = $Permission.value } }
        foreach ($Side in @{ Values = $Expected; Entries = @($Inheritable.PSBase.Values) }, @{ Values = $Current; Entries = @($Blueprint.inheritablePermissions) }) {
            $Names = @(foreach ($Entry in $Side.Entries) {
                    $ApiName = $ApiNames[[string]$Entry.resourceAppId] ?? $Entry.resourceAppId
                    switch ("$($Entry.kind)") { 'allAllowed' { "$ApiName all (Delegated)" } 'enumerated' { foreach ($Scope in $Entry.scopes) { "$ApiName $Scope (Delegated)" } } }
                    switch ("$($Entry.roleKind)") { 'allAllowed' { "$ApiName all (Application)" } 'enumerated' { foreach ($RoleId in $Entry.roleIds) { "$ApiName $($RoleNames[[string]$RoleId] ?? $RoleId) (Application)" } } }
                })
            $Side.Values.agentsInherit = $Names.Count ? (@($Names | Sort-Object -Unique) -join ', ') : 'nothing'
        }
        foreach ($Entry in $Blueprint.inheritablePermissions) {
            if (-not $Inheritable.Contains([string]$Entry.resourceAppId)) { $Inheritable[[string]$Entry.resourceAppId] = [PSCustomObject]@{ resourceAppId = $Entry.resourceAppId; kind = 'none'; scopes = @(); roleKind = 'none'; roleIds = @() } }
        }
    }
    # Carried for the executor, not graded.
    $Current.templateBody = $Template
    $Current.sponsorIds = @($SponsorNames.PSBase.Keys)
    $Current.inheritable = @($Inheritable.PSBase.Values)

    @{
        Expected = [PSCustomObject]$Expected
        Current  = [PSCustomObject]$Current
    }
}
