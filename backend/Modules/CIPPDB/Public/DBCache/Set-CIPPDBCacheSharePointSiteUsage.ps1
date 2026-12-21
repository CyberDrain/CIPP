function Set-CIPPDBCacheSharePointSiteUsage {
    <#
    .SYNOPSIS
        Caches SharePoint site listing and site usage details for a tenant

    .DESCRIPTION
        Active sites + usage from SPO admin RenderAdminListData (same source as the site browser),
        Graph getAllSites for Graph ids / sharepointIds, Get-CIPPSPOSite for file-level archive
        metrics, and a Graph lists bulk pass for AutoMapUrl. Writes the same SharePointSiteListing
        and SharePointSiteUsage property shapes consumed by Get-CIPPSharePointSiteUsageReport.

    .PARAMETER TenantFilter
        The tenant to cache SharePoint site usage for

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
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message 'Caching SharePoint site listing and usage' -sev Debug

        # Each site's storage at its first collection of the month is carried forward on its usage row,
        # so growth since the start of the previous month needs no history rows of its own
        $PreviousBySiteId = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::OrdinalIgnoreCase)
        $HistoryFields = [string[]]@('siteId', 'monthStartDate', 'monthStartStorageBytes', 'previousMonthStartDate', 'previousMonthStartStorageBytes')
        $ReportTable = Get-CippTable -tablename 'CippReportingDB'
        $SafeTenant = ConvertTo-CIPPODataFilterValue -Value $TenantFilter -Type String
        # Streamed, so only the projected fields of the previous rows are held
        Get-CIPPAzDataTableEntity @ReportTable -Filter "PartitionKey eq '$SafeTenant' and RowKey ge 'SharePointSiteUsage-' and RowKey lt 'SharePointSiteUsage.'" -Property @('PartitionKey', 'RowKey', 'Data') | & { process {
                if ($_.RowKey -eq 'SharePointSiteUsage-Count' -or -not $_.Data) { return }
                $Previous = [CIPP.CippJson]::ConvertFromJson($_.Data, $HistoryFields)
                if ($Previous.siteId) { $PreviousBySiteId[[string]$Previous.siteId] = $Previous }
            } }

        $Built = Get-CIPPSharePointSiteUsageRows -TenantFilter $TenantFilter -IncludeArchive -LogApi 'CIPPDBCache'

        $Today = (Get-Date).ToUniversalTime().ToString('yyyy-MM-dd')
        $Month = $Today.Substring(0, 7)
        foreach ($Usage in $Built.UsageRows) {
            $Previous = $null
            [void]$PreviousBySiteId.TryGetValue([string]$Usage.siteId, [ref]$Previous)
            if ($Previous -and ([string]$Previous.monthStartDate).StartsWith($Month)) {
                $Usage.monthStartDate = $Previous.monthStartDate
                $Usage.monthStartStorageBytes = $Previous.monthStartStorageBytes
                $Usage.previousMonthStartDate = $Previous.previousMonthStartDate
                $Usage.previousMonthStartStorageBytes = $Previous.previousMonthStartStorageBytes
            } else {
                if ($Previous -and $Previous.monthStartDate) {
                    $Usage.previousMonthStartDate = $Previous.monthStartDate
                    $Usage.previousMonthStartStorageBytes = $Previous.monthStartStorageBytes
                }
                $Usage.monthStartDate = $Today
                $Usage.monthStartStorageBytes = $Usage.storageUsedInBytes
            }
            if ($null -ne $Usage.previousMonthStartStorageBytes -and $null -ne $Usage.storageUsedInBytes) {
                $Usage.storageGrowthInBytes = [int64]$Usage.storageUsedInBytes - [int64]$Usage.previousMonthStartStorageBytes
                $Usage.storageGrowthSince = $Usage.previousMonthStartDate
            }
        }
        $PreviousBySiteId = $null

        Add-CIPPDbItem -TenantFilter $TenantFilter -Type 'SharePointSiteListing' -Data @($Built.SiteListing) -AddCount
        Add-CIPPDbItem -TenantFilter $TenantFilter -Type 'SharePointSiteUsage' -Data @($Built.UsageRows) -AddCount

        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message 'Cached SharePoint site listing and usage successfully' -sev Debug

    } catch {
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message "Failed to cache SharePoint site usage: $($_.Exception.Message)" -sev Error -LogData (Get-CippException -Exception $_)
    }
}
