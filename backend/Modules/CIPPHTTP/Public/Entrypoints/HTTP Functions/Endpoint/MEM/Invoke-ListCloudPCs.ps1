function Invoke-ListCloudPCs {
    <#
    .FUNCTIONALITY
        Entrypoint,TenantGroup
    .ROLE
        Endpoint.MEM.Read
    .SYNOPSIS
        Lists Windows 365 Cloud PCs.
    .DESCRIPTION
        Lists a tenant's Windows 365 Cloud PCs with their user, status, licence, provisioning policy, image, connection health, last action and disk encryption. A tenant without Windows 365 has none. tenantFilter=AllTenants reads the cached results of every tenant.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $TenantFilter = $Request.Query.tenantFilter
    # Only the Cloud PC behind this Intune device, for the device page
    $ManagedDeviceId = $Request.Query.managedDeviceId
    if ($ManagedDeviceId -and -not (Test-IsGuid -String $ManagedDeviceId)) {
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = 'managedDeviceId must be an Intune device id.' })
    }
    # Without it Graph reports newer statuses (moving region, preparing, failover) as unknownFutureValue
    $Prefer = @{ Prefer = 'include-unknown-enum-members' }
    $Select = 'id,displayName,userPrincipalName,status,servicePlanName,provisioningPolicyName,imageDisplayName,managedDeviceId,managedDeviceName,diskEncryptionState,gracePeriodEndDateTime,lastModifiedDateTime,connectivityResult,lastRemoteActionResult'

    try {
        $Metadata = [PSCustomObject]@{}
        $CloudPCs = if ($TenantFilter -eq 'AllTenants') {
            $CacheStatus = @{}
            $Cached = Get-GraphRequestList -TenantFilter 'AllTenants' -Endpoint 'deviceManagement/virtualEndpoint/cloudPCs' -Parameters @{ '$select' = $Select } -CacheStatus $CacheStatus -ExtraHeaders $Prefer
            if ($Cached.Queued -eq $true) {
                $Metadata = [PSCustomObject]@{ Queued = $true; QueueMessage = $Cached.QueueMessage; QueueId = $Cached.QueueId }
            } else {
                $Metadata = [PSCustomObject]@{ QueueId = $CacheStatus.QueueId; CachedTenants = $CacheStatus.CachedTenants; ExpectedTenants = $CacheStatus.ExpectedTenants }
                $Cached
            }
        } elseif (Test-CIPPTenantHasWindows365 -TenantFilter $TenantFilter) {
            $Uri = "https://graph.microsoft.com/beta/deviceManagement/virtualEndpoint/cloudPCs?`$select=$Select$(if ($ManagedDeviceId) { "&`$filter=managedDeviceId eq '$ManagedDeviceId'" })"
            New-GraphGetRequest -uri $Uri -tenantid $TenantFilter -extraHeaders $Prefer
        }
        # Rows that only carry a tenant's error are left out: most are tenants without Windows 365.
        $Results = @(foreach ($CloudPC in $CloudPCs) { if ($CloudPC.id) { $CloudPC } })
        $StatusCode = [HttpStatusCode]::OK
        $Body = @{ Results = $Results; Metadata = $Metadata }
    } catch {
        $Body = if ($_.Exception.Message -match 'Access is denied') {
            "CIPP can't read this tenant's Cloud PCs yet. Refresh the tenant's permissions (CPV), then try again."
        } else {
            "Could not load the Cloud PCs: $(Get-NormalizedError -Message $_.Exception.Message)"
        }
        $StatusCode = Get-CippErrorStatusCode -ErrorRecord $_
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = $Body
        })
}
