function Add-CIPPServicePrincipalDirectoryRole {
    <#
    .SYNOPSIS
        Assigns Entra directory roles to a service principal tenant-wide, skipping roles it already holds.
    .DESCRIPTION
        Returns one @{ resultText; state } per requested role and logs each assignment. Throws ArgumentException
        when the service principal is the CIPP-SAM application or a role does not exist in the tenant.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$TenantFilter,
        [Parameter(Mandatory = $true)][string]$ServicePrincipalId,
        [Parameter(Mandatory = $true)][string[]]$RoleDefinitionIds,
        $Headers,
        [string]$APIName = 'Add Directory Role'
    )

    $RoleUri = 'https://graph.microsoft.com/v1.0/roleManagement/directory'
    $Sp = New-GraphGetRequest -uri "https://graph.microsoft.com/v1.0/servicePrincipals/$ServicePrincipalId`?`$select=id,appId,displayName" -tenantid $TenantFilter
    $SamAppId = [System.Environment]::GetEnvironmentVariable('ApplicationID')
    if ($SamAppId -and $Sp.appId -eq $SamAppId) {
        throw [System.ArgumentException]::new('Refusing to change the directory roles of the CIPP-SAM application itself.')
    }
    $RoleNames = @{}
    foreach ($Definition in @(New-GraphGetRequest -uri "$RoleUri/roleDefinitions?`$select=id,displayName" -tenantid $TenantFilter)) {
        if ($Definition.id) { $RoleNames[$Definition.id] = $Definition.displayName }
    }
    $Unknown = $RoleDefinitionIds.Where({ -not $RoleNames.ContainsKey($_) })
    if ($Unknown.Count -gt 0) {
        throw [System.ArgumentException]::new("Unknown directory role(s): $($Unknown -join ', ')")
    }
    $Held = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($Assignment in @(New-GraphGetRequest -uri "$RoleUri/roleAssignments?`$filter=principalId eq '$ServicePrincipalId'" -tenantid $TenantFilter)) {
        if (($Assignment.directoryScopeId ?? '/') -eq '/') { $null = $Held.Add("$($Assignment.roleDefinitionId)") }
    }

    foreach ($RoleDefinitionId in $RoleDefinitionIds) {
        $Name = $RoleNames[$RoleDefinitionId]
        if ($Held.Contains($RoleDefinitionId)) {
            [pscustomobject]@{ resultText = "$($Sp.displayName) already holds $Name"; state = 'success' }
            continue
        }
        try {
            $Body = ConvertTo-Json -Compress -InputObject @{ principalId = $ServicePrincipalId; roleDefinitionId = $RoleDefinitionId; directoryScopeId = '/' }
            $null = New-GraphPOSTRequest -uri "$RoleUri/roleAssignments" -tenantid $TenantFilter -type POST -body $Body
            $Message = "Assigned $Name to $($Sp.displayName)"
            Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message $Message -Sev 'Info'
            [pscustomobject]@{ resultText = $Message; state = 'success' }
        } catch {
            $ErrorMessage = Get-CippException -Exception $_
            $Message = "Failed to assign $Name to $($Sp.displayName): $($ErrorMessage.NormalizedError)"
            Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message $Message -Sev 'Error' -LogData $ErrorMessage
            [pscustomobject]@{ resultText = $Message; state = 'error' }
        }
    }
}
