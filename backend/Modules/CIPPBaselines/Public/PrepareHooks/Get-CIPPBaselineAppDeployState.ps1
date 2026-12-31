function Get-CIPPBaselineAppDeployState {
    <#
    .SYNOPSIS
        Prepare hook for AppDeploy: presence of the configured applications.
    .DESCRIPTION
        Grades an empty missing-apps list against the ServicePrincipals cache, the classic's
        exact check. Copy mode checks the configured app ids against appId and
        applicationTemplateId; template mode resolves each App Approval template to its
        type-specific identity - display name for manifests, gallery template id for gallery
        apps, app id for enterprise apps. Enterprise app templates with directory roles also grade
        an empty missing-roles list against the RoleAssignments cache (tenant-wide assignments).
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        $Item,
        $TenantFilter
    )

    $ServicePrincipals = @(Get-CIPPBaselineCacheRows -TenantFilter $TenantFilter -Type 'ServicePrincipals' -Fields 'id', 'AppId', 'applicationTemplateId', 'displayName')
    if ($ServicePrincipals.Count -eq 0 -and -not (Test-CIPPBaselineCacheCollected -TenantFilter $TenantFilter -Type 'ServicePrincipals')) {
        return @{ Current = $null }
    }

    $V = $Item.Variables
    $Mode = [string]($V.mode.value ?? $V.mode ?? 'copy')
    $MissingApps = [System.Collections.Generic.List[string]]::new()
    $RoleChecks = [System.Collections.Generic.List[object]]::new()

    if ($Mode -eq 'template') {
        $TemplateIds = @($V.templateIds | ForEach-Object { "$($_.value ?? $_)" } | Where-Object { $_ })
        if ($TemplateIds.Count -eq 0) { return @{ Current = $null; ConfigError = $true } }
        $Table = Get-CIPPTable -TableName 'templates'
        foreach ($TemplateId in $TemplateIds) {
            $Template = Get-CIPPAzDataTableEntity @Table -Filter "PartitionKey eq 'AppApprovalTemplate' and RowKey eq '$TemplateId'"
            if (-not $Template) { continue }
            $TemplateData = $Template.JSON | ConvertFrom-Json
            $AppType = "$($TemplateData.AppType ?? 'EnterpriseApp')"
            $IsAppMissing = switch ($AppType) {
                'ApplicationManifest' { "$($TemplateData.AppName)" -notin @($ServicePrincipals.displayName) }
                'GalleryTemplate' { "$($TemplateData.GalleryTemplateId)" -notin @($ServicePrincipals.applicationTemplateId) }
                default { "$($TemplateData.AppId)" -notin @($ServicePrincipals.appId) }
            }
            if ($IsAppMissing) {
                $MissingApps.Add("$($TemplateData.AppName ?? $TemplateData.AppId ?? $TemplateData.GalleryTemplateId)")
            }
            if ($AppType -eq 'EnterpriseApp' -and @($TemplateData.DirectoryRoles).Where({ $_ }).Count -gt 0) {
                $RoleChecks.Add(@{ AppId = "$($TemplateData.AppId)"; Roles = @($TemplateData.DirectoryRoles).Where({ $_ }) })
            }
        }
    } else {
        $AppsToAdd = @("$($V.appids)" -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
        if ($AppsToAdd.Count -eq 0) { return @{ Current = $null; ConfigError = $true } }
        foreach ($App in $AppsToAdd) {
            if ($App -notin @($ServicePrincipals.appId) -and $App -notin @($ServicePrincipals.applicationTemplateId)) {
                $MissingApps.Add($App)
            }
        }
    }

    $Expected = [ordered]@{ missingApps = @() }
    $Current = [ordered]@{ missingApps = @($MissingApps | Sort-Object) }
    if ($RoleChecks.Count -gt 0) {
        $SpIdByAppId = @{}
        foreach ($Sp in $ServicePrincipals) { if ($Sp.appId) { $SpIdByAppId["$($Sp.appId)"] = "$($Sp.id)" } }
        $Held = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($Assignment in @(Get-CIPPBaselineCacheRows -TenantFilter $TenantFilter -Type 'RoleAssignments' -Fields 'principalId', 'roleDefinitionId', 'directoryScopeId')) {
            if ("$($Assignment.directoryScopeId)" -in @('', '/')) { $null = $Held.Add("$($Assignment.principalId)|$($Assignment.roleDefinitionId)") }
        }
        $MissingRoles = [System.Collections.Generic.List[string]]::new()
        foreach ($Check in $RoleChecks) {
            $SpId = $SpIdByAppId[$Check.AppId]
            foreach ($Role in $Check.Roles) {
                $RoleId = "$($Role.value ?? $Role)"
                if (-not $SpId -or -not $Held.Contains("$SpId|$RoleId")) { $MissingRoles.Add("$($Role.label ?? $RoleId)") }
            }
        }
        $Expected.missingRoles = @()
        $Current.missingRoles = @($MissingRoles | Sort-Object)
    }

    @{
        Expected = [PSCustomObject]$Expected
        Current  = [PSCustomObject]$Current
    }
}
