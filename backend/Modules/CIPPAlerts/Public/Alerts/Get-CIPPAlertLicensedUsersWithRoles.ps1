function Get-CIPPAlertLicensedUsersWithRoles {
    <#
    .FUNCTIONALITY
        Entrypoint
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory = $false)]
        [Alias('input')]
        $InputValue,
        $TenantFilter
    )

    # Licenses excluded in Settings > Licenses, both 'Excluded Everywhere' and 'Excluded from Alerts Only', do not count
    $ExcludedSkuIds = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    try {
        $LicenseTable = Get-CIPPTable -TableName ExcludedLicenses
        foreach ($ExcludedSku in (Get-CIPPAzDataTableEntity @LicenseTable -Filter "PartitionKey eq 'License'" -ErrorAction Stop)) {
            [void]$ExcludedSkuIds.Add([string]$ExcludedSku.GUID)
        }
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        Write-LogMessage -API 'Alerts' -tenant $TenantFilter -message "Could not read excluded licenses for licensed users with roles alert on $($TenantFilter): $($ErrorMessage.NormalizedError)" -sev Error -LogData $ErrorMessage
        return
    }

    $Users = New-GraphGetRequest -uri "https://graph.microsoft.com/beta/users?`$top=999&`$select=userPrincipalName,assignedLicenses,displayName" -tenantid $TenantFilter
    $LicensedUsers = @($Users).Where({ @($_.assignedLicenses).Where({ $_.skuId -and -not $ExcludedSkuIds.Contains([string]$_.skuId) }, 'First').Count -gt 0 })
    if (-not $LicensedUsers -or $LicensedUsers.Count -eq 0) {
        Write-Information "No licensed users found for tenant $TenantFilter"
        Write-AlertTrace -cmdletName $MyInvocation.MyCommand -tenantFilter $TenantFilter -data $null
        return
    }
    # Get all directory roles with their members
    $DirectoryRoles = New-GraphGetRequest -uri "https://graph.microsoft.com/beta/directoryRoles?`$expand=members" -tenantid $TenantFilter
    if (-not $DirectoryRoles -or $DirectoryRoles.Count -eq 0) {
        Write-Information "No directory roles found for tenant $TenantFilter"
        Write-AlertTrace -cmdletName $MyInvocation.MyCommand -tenantFilter $TenantFilter -data $null
        return
    }
    $RoleMemberUpns = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($Role in $DirectoryRoles) {
        foreach ($Member in $Role.members) {
            if ($Member.userPrincipalName) { [void]$RoleMemberUpns.Add($Member.userPrincipalName) }
        }
    }
    $UsersToAlertOn = $LicensedUsers.Where({ $RoleMemberUpns.Contains([string]$_.userPrincipalName) })


    if ($UsersToAlertOn.Count -eq 0) {
        Write-Information "No licensed users with roles found for tenant $TenantFilter"
    }
    Write-AlertTrace -cmdletName $MyInvocation.MyCommand -tenantFilter $TenantFilter -data $UsersToAlertOn


}
