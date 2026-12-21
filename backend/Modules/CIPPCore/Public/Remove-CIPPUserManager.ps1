function Remove-CIPPUserManager {
    [CmdletBinding()]
    param (
        $UserID,
        $Username,
        $TenantFilter,
        $APIName = 'Remove Manager',
        $Headers
    )

    try {
        # Graph also answers 204 when the user has no manager, so there is no separate "nothing to remove" case.
        $null = New-GraphPOSTRequest -uri "https://graph.microsoft.com/v1.0/users/$UserID/manager/`$ref" -tenantid $TenantFilter -type DELETE
        $Result = "Removed the manager of $Username"
        Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message $Result -Sev 'Info'
        return $Result
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        $Result = "Failed to remove the manager of $Username`: $($ErrorMessage.NormalizedError)"
        Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message $Result -Sev 'Error' -LogData $ErrorMessage
        return $Result
    }
}
