function Get-CippTestPrivilegedApp {
    <#
    .SYNOPSIS
    Internal helper that returns the service principals holding High or Critical permissions from Config/RiskyPermissions.json.
    .DESCRIPTION
    Reads app role assignments (application permissions) and OAuth2 permission grants (delegated permissions). Each
    result has Id, Sp (the service principal), Risk ('High' or 'Critical') and the Delegated and Application permission names.
    #>
    [CmdletBinding()]
    param($ServicePrincipals, $AppRoleAssignments, $Grants)

    $Catalog = Get-CIPPRiskyPermissionCatalog
    $SpById = @{}
    foreach ($Sp in $ServicePrincipals) { $SpById[[string]$Sp.id] = $Sp }

    $Hits = [System.Collections.Generic.List[object]]::new()
    foreach ($Assignment in $AppRoleAssignments) {
        $Api = $Catalog.ApiByAppId[[string]$SpById[[string]$Assignment.resourceId].appId]
        $Entry = $null
        if ($Api -and $Catalog.Application.TryGetValue("$Api|$($Assignment.appRoleId)", [ref]$Entry)) {
            $Hits.Add(@([string]$Assignment.principalId, $Entry, 'Application'))
        }
    }
    foreach ($Grant in $Grants) {
        $Api = $Catalog.ApiByAppId[[string]$SpById[[string]$Grant.resourceId].appId]
        if (-not $Api) { continue }
        foreach ($Scope in ([string]$Grant.scope).Split(' ', [System.StringSplitOptions]::RemoveEmptyEntries)) {
            $Entry = $null
            if ($Catalog.Delegated.TryGetValue("$Api|$Scope", [ref]$Entry)) { $Hits.Add(@([string]$Grant.clientId, $Entry, 'Delegated')) }
        }
    }

    $Privileged = @{}
    foreach ($Hit in $Hits) {
        $ClientId, $Entry, $Kind = $Hit
        if ($Entry.impact -notin 'High', 'Critical' -or -not $SpById.ContainsKey($ClientId)) { continue }
        $App = $Privileged[$ClientId]
        if (-not $App) {
            $App = [PSCustomObject]@{ Id = $ClientId; Sp = $SpById[$ClientId]; Risk = 'High'; Delegated = [System.Collections.Generic.SortedSet[string]]::new(); Application = [System.Collections.Generic.SortedSet[string]]::new() }
            $Privileged[$ClientId] = $App
        }
        if ($Entry.impact -eq 'Critical') { $App.Risk = 'Critical' }
        [void]$App.$Kind.Add([string]$Entry.name)
    }
    $Privileged.Values
}
