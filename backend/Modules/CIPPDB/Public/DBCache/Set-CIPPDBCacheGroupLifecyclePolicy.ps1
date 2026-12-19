function Set-CIPPDBCacheGroupLifecyclePolicy {
    <#
    .SYNOPSIS
        Caches the Microsoft 365 group expiration (lifecycle) policy for a tenant

    .PARAMETER TenantFilter
        The tenant to cache the group lifecycle policy for

    .PARAMETER QueueId
        The queue ID to update with total tasks (optional)
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$TenantFilter,
        [string]$QueueId
    )

    try {
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message 'Caching group lifecycle policy' -sev Debug
        $Policies = @(@(New-GraphGetRequest -uri 'https://graph.microsoft.com/v1.0/groupLifecyclePolicies' -tenantid $TenantFilter).Where({ $_.id }))
        foreach ($Policy in $Policies) {
            if ($Policy.managedGroupTypes -ne 'Selected') { continue }
            # Graph only lists a policy's groups per group, and expirationDateTime outlives a group's removal.
            $Requests = foreach ($Group in @(New-GraphGetRequest -uri "https://graph.microsoft.com/v1.0/groups?`$filter=groupTypes/any(c:c eq 'Unified')&`$select=id&`$top=999" -tenantid $TenantFilter -ComplexFilter)) {
                @{ id = $Group.id; method = 'GET'; url = "/groups/$($Group.id)/groupLifecyclePolicies?`$select=id" }
            }
            $GroupIds = @(if ($Requests) {
                    foreach ($Result in @(New-GraphBulkRequest -Requests @($Requests) -tenantid $TenantFilter -Version 'v1.0')) {
                        if ($Policy.id -in @($Result.body.value.id)) { $Result.id }
                    }
                })
            $Policy.PSObject.Properties.Add([psnoteproperty]::new('groupIds', $GroupIds))
        }
        Add-CIPPDbItem -TenantFilter $TenantFilter -Type 'GroupLifecyclePolicy' -Data $Policies -AddCount -ClearOnEmpty
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message 'Cached group lifecycle policy successfully' -sev Debug
    } catch {
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message "Failed to cache group lifecycle policy: $($_.Exception.Message)" -sev Error
    }
}
