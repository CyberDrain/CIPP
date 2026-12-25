function Test-CippPrivilegedUserRestricted {
    <#
    .SYNOPSIS
        Returns $true when the current request, or the scheduled task being run, may not manage privileged users.
    .DESCRIPTION
        True when the caller lacks Identity.PrivilegedUser.ReadWrite, or the running scheduled task was queued by such
        a caller. Work outside a request that no restricted caller queued returns $false.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param()

    if ($script:CippPrivilegedUserRestrictedStorage -and $script:CippPrivilegedUserRestrictedStorage.Value) { return $true }
    $Allowed = Get-CippRequestAllowedPermissions
    return ($null -ne $Allowed -and $Allowed -notcontains 'Identity.PrivilegedUser.ReadWrite')
}
