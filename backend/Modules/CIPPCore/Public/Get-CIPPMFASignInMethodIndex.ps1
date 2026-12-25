function Get-CIPPMFASignInMethodIndex {
    <#
    .SYNOPSIS
        The on-demand MFASignInMethods lookup for one tenant, keyed by user id
    .DESCRIPTION
        Fills the MFA report's registration fields on tenants without Entra ID P1. Empty when no lookup has been run.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$TenantFilter)

    $Index = @{}
    foreach ($Row in @(Get-CIPPDbItem -TenantFilter $TenantFilter -Type 'MFASignInMethods')) {
        if ($Row.RowKey -eq 'MFASignInMethods-Count' -or -not $Row.Data) { continue }
        $Lookup = $Row.Data | ConvertFrom-Json -AsHashtable
        if ($Lookup['id']) { $Index[[string]$Lookup['id']] = $Lookup }
    }
    $Index
}
