function Resolve-CIPPGroupOwner {
    <#
    .SYNOPSIS
        Resolves group owners to directory object ids in a tenant
    .DESCRIPTION
        Each owner is a directory object id, an enterprise app's application ID or a user's sign-in name, as a string
        or a { label, value } option, variables allowed. Throws naming every owner the tenant does not have.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        $Owners,
        [string]$TenantFilter
    )

    $Names = @(foreach ($Owner in @($Owners)) { (Get-CIPPTextReplacement -TenantFilter $TenantFilter -Text "$($Owner.value ?? $Owner)").Trim() }).Where({ $_ })
    if ($Names.Count -eq 0) { return }
    $Requests = for ($i = 0; $i -lt $Names.Count; $i++) {
        if ($Names[$i] -as [guid]) {
            @{ id = "$i-object"; method = 'GET'; url = "directoryObjects/$($Names[$i])?`$select=id" }
            @{ id = "$i-app"; method = 'GET'; url = "servicePrincipals(appId='$($Names[$i])')?`$select=id" }
        } else {
            @{ id = "$i-user"; method = 'GET'; url = "users/$([uri]::EscapeDataString($Names[$i]))?`$select=id" }
        }
    }
    $Ids = @{}
    foreach ($Response in @(New-GraphBulkRequest -tenantid $TenantFilter -Requests @($Requests))) {
        if ($Response.body.id) { $Ids[[string]$Response.id] = $Response.body.id }
    }
    $NotFound = [System.Collections.Generic.List[string]]::new()
    $Resolved = for ($i = 0; $i -lt $Names.Count; $i++) {
        $Id = $Ids["$i-object"] ?? $Ids["$i-app"] ?? $Ids["$i-user"]
        if ($Id) { $Id } else { $NotFound.Add($Names[$i]) }
    }
    if ($NotFound.Count -gt 0) { throw "These owners were not found in the tenant: $($NotFound -join ', ')" }
    $Resolved
}
