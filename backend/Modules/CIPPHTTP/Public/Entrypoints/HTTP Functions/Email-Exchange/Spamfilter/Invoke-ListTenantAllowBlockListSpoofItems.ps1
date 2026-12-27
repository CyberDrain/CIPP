function Invoke-ListTenantAllowBlockListSpoofItems {
    <#
    .FUNCTIONALITY
        Entrypoint,TenantGroup
    .ROLE
        Exchange.SpamFilter.Read
    .DESCRIPTION
        Lists the spoofed sender pairs of the Exchange Online tenant allow/block list: the spoofed sender, the sending infrastructure, whether the sender's domain is internal or external, and whether the pair is allowed or blocked. Supports UseReportDB=true to read the reporting database cache; AllTenants always reads the cache.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)
    $TenantFilter = $Request.Query.tenantFilter
    # Serve from the reporting database cache instead of live Exchange. Required for AllTenants.
    $UseReportDB = $Request.Query.UseReportDB -eq $true

    $ReadCache = {
        param($Tenant)
        $Rows = @(Get-CIPPDbItem -TenantFilter $Tenant -Type 'ExoTenantAllowBlockListSpoofItems')
        if ($Rows.Count -eq 0) {
            throw [System.Management.Automation.ItemNotFoundException]::new("No spoofed senders cached for $Tenant. Sync the report data first.")
        }
        foreach ($Row in $Rows) {
            if ($Row.RowKey -eq 'ExoTenantAllowBlockListSpoofItems-Count') { continue }
            $Item = [CIPP.CippJson]::ConvertFromJson($Row.Data, $null)
            $Item.PSObject.Properties.Add([psnoteproperty]::new('Tenant', $Tenant))
            $Item.PSObject.Properties.Add([psnoteproperty]::new('CacheTimestamp', $Row.Timestamp))
            $Item
        }
    }

    try {
        if ($TenantFilter -eq 'AllTenants' -or $UseReportDB) {
            if ($Request.Query.manualPagination -eq $true) {
                # Cached rows per page, clamped between 250 and 10000. Defaults to 5000. Pages hold whole tenants.
                $PageSize = $Request.Query.PageSize -as [int]
                return ([HttpResponseContext]@{
                        StatusCode = [HttpStatusCode]::OK
                        # Continuation token from the previous page's Metadata.nextLink; opaque to callers.
                        Body       = Get-CIPPReportPage -TenantFilter $TenantFilter -Type 'ExoTenantAllowBlockListSpoofItems' -PageSize $PageSize -ContinuationToken $Request.Query.nextLink -Report $ReadCache
                    })
            }
            if ($TenantFilter -ne 'AllTenants') {
                $Results = & $ReadCache $TenantFilter
            } else {
                # -ByTenant returns an ordered domain -> rows dictionary for the caller's tenants, read one partition at a time
                $ByTenant = Get-CIPPDbItem -TenantFilter $TenantFilter -Type 'ExoTenantAllowBlockListSpoofItems' -ByTenant
                $Results = foreach ($Tenant in $ByTenant.PSBase.Keys) {
                    foreach ($Row in $ByTenant[$Tenant]) {
                        $Item = try { [CIPP.CippJson]::ConvertFromJson($Row.Data, $null) } catch { continue }
                        $Item.PSObject.Properties.Add([psnoteproperty]::new('Tenant', $Tenant))
                        $Item.PSObject.Properties.Add([psnoteproperty]::new('CacheTimestamp', $Row.Timestamp))
                        $Item
                    }
                }
            }
        } else {
            $Results = foreach ($Item in (New-ExoRequest -tenantid $TenantFilter -cmdlet 'Get-TenantAllowBlockListSpoofItems')) {
                if (-not $Item.Identity) { continue }
                [PSCustomObject]@{
                    Identity              = $Item.Identity
                    SpoofedUser           = $Item.SpoofedUser
                    SendingInfrastructure = $Item.SendingInfrastructure
                    SpoofType             = $Item.SpoofType
                    Action                = $Item.Action
                    Tenant                = $TenantFilter
                }
            }
        }
        $Body = @($Results)
        $StatusCode = [HttpStatusCode]::OK
    } catch {
        $Body = @{ Results = Get-NormalizedError -Message $_.Exception.Message }
        $StatusCode = Get-CippErrorStatusCode -ErrorRecord $_
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = $Body
        })
}
