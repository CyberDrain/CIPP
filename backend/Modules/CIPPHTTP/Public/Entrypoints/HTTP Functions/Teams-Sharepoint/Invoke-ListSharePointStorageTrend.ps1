function Invoke-ListSharePointStorageTrend {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        Sharepoint.Admin.Read
    .SYNOPSIS
        Daily SharePoint and OneDrive storage totals for a tenant
    .DESCRIPTION
        Returns the tenant's total SharePoint and OneDrive storage used for each of the last 180 days, oldest first,
        from the reporting database. The SharePoint usage report cache collects it.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)
    $TenantFilter = $Request.Query.tenantFilter

    if (-not $TenantFilter -or $TenantFilter -eq 'AllTenants') {
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = @{ Results = 'Select a single tenant to see its storage trend.' } })
    }

    try {
        # Row keys end in the report date, so the rows come back oldest first
        $Rows = foreach ($Item in Get-CIPPDbItem -TenantFilter $TenantFilter -Type 'SharePointStorageTrend') {
            if ($Item.RowKey -eq 'SharePointStorageTrend-Count' -or -not $Item.Data) { continue }
            [CIPP.CippJson]::ConvertFromJson($Item.Data, $null)
        }
        if (-not $Rows) {
            return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::NotFound; Body = @{ Results = 'No storage trend has been collected for this tenant yet. Sync the SharePoint usage report first.' } })
        }
        $StatusCode = [HttpStatusCode]::OK
        $Body = @($Rows)
    } catch {
        $StatusCode = Get-CippErrorStatusCode -ErrorRecord $_
        $Body = @{ Results = "Failed to read the storage trend: $($_.Exception.Message)" }
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = $Body
        })
}
