function Get-CIPPSharePointSiteUsageRows {
    <#
    .SYNOPSIS
        Builds SharePoint site listing and usage rows from SPO admin RLD plus Graph enrichment.

    .DESCRIPTION
        Active sites and usage metrics come from SPO admin RenderAdminListData, read once per geo
        on Multi-Geo tenants. Graph getAllSites supplies webId, composite ids and the geo hosts; an optional Get-CIPPSPOSite pass adds file-level archive
        fields; a Graph lists bulk pass fills AutoMapUrl. Used by the site usage cache collector
        and the live Invoke-ListSites SharePoint path.

    .PARAMETER TenantFilter
        Tenant to query.

    .PARAMETER IncludeArchive
        When set, merges ArchivedFileDiskUsed and AllowFileArchive from Get-CIPPSPOSite.

    .PARAMETER LogApi
        API name passed to Write-LogMessage for warnings and errors.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$TenantFilter,

        [switch]$IncludeArchive,

        [string]$LogApi = 'SharePointSiteUsage'
    )

    $Tenant = Get-Tenants -TenantFilter $TenantFilter
    $TenantId = $Tenant.customerId
    $ReportRefreshDate = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')

    $SharePointInfo = Get-SharePointAdminLink -Public $false -tenantFilter $TenantFilter

    $GraphBulk = New-GraphBulkRequest -tenantid $TenantFilter -Requests @(
        @{
            id     = 'listAllSites'
            method = 'GET'
            url    = "sites/getAllSites?`$filter=isPersonalSite eq false&`$select=id,createdDateTime,displayName,isPersonalSite,webUrl,sharepointIds,siteCollection&`$top=999"
        }
    ) -asapp $true
    $SitesResponse = @($GraphBulk | Where-Object { $_.id -eq 'listAllSites' }) | Select-Object -First 1
    if ($null -eq $SitesResponse) {
        throw 'getAllSites response missing from Graph bulk batch'
    }
    if ($SitesResponse.status -and $SitesResponse.status -ne 200) {
        throw ($SitesResponse.body.error.message ?? "getAllSites failed with status $($SitesResponse.status)")
    }

    $GraphBySiteId = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::OrdinalIgnoreCase)
    $GraphByWebUrl = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::OrdinalIgnoreCase)
    # Each geo of a Multi-Geo tenant has its own host and admin centre; getAllSites spans them all.
    $AdminUrlByHost = @{}
    $DataLocationByHost = @{}
    $AdminUrls = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    [void]$AdminUrls.Add($SharePointInfo.AdminUrl)
    foreach ($GraphSite in @($SitesResponse.body.value)) {
        if ($null -eq $GraphSite) { continue }
        $Guid = [string]$GraphSite.sharepointIds.siteId
        if (-not [string]::IsNullOrWhiteSpace($Guid)) {
            $GraphBySiteId[$Guid.Trim('{}').ToLowerInvariant()] = $GraphSite
        }
        if (-not [string]::IsNullOrWhiteSpace($GraphSite.webUrl)) {
            $GraphByWebUrl[$GraphSite.webUrl.TrimEnd('/').ToLowerInvariant()] = $GraphSite
            $SiteHost = ([uri]$GraphSite.webUrl).Host
            if (-not $AdminUrlByHost.ContainsKey($SiteHost)) {
                $AdminUrlByHost[$SiteHost] = (Get-SharePointAdminLink -Public $false -tenantFilter $TenantFilter -SiteUrl $GraphSite.webUrl).AdminUrl
                [void]$AdminUrls.Add($AdminUrlByHost[$SiteHost])
            }
            if ($GraphSite.siteCollection.dataLocationCode) { $DataLocationByHost[$SiteHost] = $GraphSite.siteCollection.dataLocationCode }
        }
    }

    $AdminRows = @(foreach ($GeoAdminUrl in $AdminUrls) {
            Get-CIPPSPOAdminListData -TenantFilter $TenantFilter -AdminUrl $GeoAdminUrl -Type SharePoint -RowLimit 5000 -ViewFields @(
                'Title', 'SiteUrl', 'SiteId', 'StorageUsed', 'StorageQuota', 'NumOfFiles', 'TemplateName', 'TimeCreated', 'SiteOwnerName', 'SiteOwnerEmail', 'LastActivityOn', 'ArchiveStatus',
                'GroupId', 'HubSiteId', 'ExternalSharing', 'SensitivityLabel', 'ChannelType', 'RestrictContentOrgWideSearch', 'BlockDownloadPolicy', 'ConditionalAccessPolicy', 'PageViews', 'PagesVisited'
            )
        })

    $RequestId = 0
    $MissingSiteRequests = foreach ($Row in $AdminRows) {
        $RowUrl = ([string]$Row.SiteUrl).TrimEnd('/')
        $RowSiteId = ([string]$Row.SiteId).Trim('{}')
        if ([string]::IsNullOrWhiteSpace($RowUrl) -or $GraphByWebUrl.ContainsKey($RowUrl) -or ($RowSiteId -and $GraphBySiteId.ContainsKey($RowSiteId))) { continue }
        $SiteUri = [System.Uri]$RowUrl
        @{
            id     = [string]$RequestId++
            method = 'GET'
            url    = "sites/$($SiteUri.Host):$($SiteUri.AbsolutePath)?`$select=id,createdDateTime,displayName,webUrl,sharepointIds"
        }
    }
    if (@($MissingSiteRequests).Count -gt 0) {
        foreach ($Response in @(New-GraphBulkRequest -tenantid $TenantFilter -Requests @($MissingSiteRequests) -asapp $true | Where-Object { $_.status -eq 200 })) {
            $GraphBySiteId[([string]$Response.body.sharepointIds.siteId).Trim('{}').ToLowerInvariant()] = $Response.body
            $GraphByWebUrl[$Response.body.webUrl.TrimEnd('/').ToLowerInvariant()] = $Response.body
        }
    }

    $ArchiveByUrl = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::OrdinalIgnoreCase)
    if ($IncludeArchive) {
        try {
            Get-CIPPSPOSite -TenantFilter $TenantFilter -UseCertificate -Properties 'ArchivedFileDiskUsed', 'AllowFileArchive' | & { process {
                    if ([string]::IsNullOrWhiteSpace($_.Url)) { return }
                    $ArchiveByUrl[$_.Url.TrimEnd('/').ToLowerInvariant()] = @{
                        archivedFileDiskUsedBytes = $_.ArchivedFileDiskUsed
                        allowFileArchive          = $_.AllowFileArchive
                    }
                } }
        } catch {
            if ($_.Exception.Data['SPOAccessDenied']) {
                Write-LogMessage -API $LogApi -tenant $TenantFilter -message $_.Exception.Message -sev Warning
            } else {
                Write-LogMessage -API $LogApi -tenant $TenantFilter -message "SharePoint file archive enrichment skipped: $($_.Exception.Message)" -sev Warning -LogData (Get-CippException -Exception $_)
            }
        }
    }

    $SiteListing = [System.Collections.Generic.List[object]]::new()
    $UsageRows = [System.Collections.Generic.List[object]]::new()
    $EmptyGuid = [guid]::Empty.ToString()

    foreach ($Row in $AdminRows) {
        if ($null -eq $Row) { continue }

        $RowUrl = [string]$Row.SiteUrl
        $RowTitle = [string]$Row.Title
        $RowSiteId = ([string]$Row.SiteId).Trim('{}')
        if ([string]::IsNullOrWhiteSpace($RowSiteId) -and [string]::IsNullOrWhiteSpace($RowUrl)) { continue }

        $GraphSite = $null
        if (-not [string]::IsNullOrWhiteSpace($RowSiteId)) {
            $GraphSite = $GraphBySiteId[$RowSiteId.ToLowerInvariant()]
        }
        if (-not $GraphSite -and $RowUrl) {
            $GraphSite = $GraphByWebUrl[$RowUrl.TrimEnd('/').ToLowerInvariant()]
        }

        $SiteGuid = if ($GraphSite -and $GraphSite.sharepointIds.siteId) { [string]$GraphSite.sharepointIds.siteId } else { $RowSiteId }
        $SiteGuid = $SiteGuid.Trim('{}')
        if ([string]::IsNullOrWhiteSpace($SiteGuid)) { continue }

        $OwnerEmail = [string]$Row.SiteOwnerEmail
        $OwnerName = [string]$Row.SiteOwnerName
        if ([string]::IsNullOrWhiteSpace($OwnerName)) { $OwnerName = $OwnerEmail }

        # The admin list returns an empty GUID, in braces, for a site with no group or hub
        $GroupId = ([string]$Row.GroupId).Trim('{}').ToLowerInvariant()
        if ($GroupId -eq '' -or $GroupId -eq $EmptyGuid) { $GroupId = $null }
        $HubSiteId = ([string]$Row.HubSiteId).Trim('{}').ToLowerInvariant()
        if ($HubSiteId -eq '' -or $HubSiteId -eq $EmptyGuid) { $HubSiteId = $null }

        $ListingItem = [PSCustomObject]@{
            id              = $(if ($GraphSite -and $GraphSite.id) { $GraphSite.id } else { $SiteGuid })
            sharepointIds   = [PSCustomObject]@{
                siteId = $SiteGuid
                webId  = $(if ($GraphSite -and $GraphSite.sharepointIds.webId) { $GraphSite.sharepointIds.webId } else { $null })
            }
            createdDateTime = $(if ($Row.TimeCreated) { $Row.TimeCreated } elseif ($GraphSite) { $GraphSite.createdDateTime } else { $null })
            displayName     = $(if ($RowTitle) { $RowTitle } elseif ($GraphSite) { $GraphSite.displayName } else { $SiteGuid })
            webUrl          = $(if ($RowUrl) { $RowUrl } elseif ($GraphSite) { $GraphSite.webUrl } else { $null })
            isPersonalSite  = $false
            archiveStatus   = switch ([string]$Row.ArchiveStatus) {
                '' { 'active' }
                'None' { 'active' }
                'NotArchived' { 'active' }
                'RecentlyArchived' { 'archived' }
                'FullyArchived' { 'archived' }
                'Reactivating' { 'reactivating' }
                default { 'unknown' }
            }
            dataLocation    =$(if ($RowUrl -and $DataLocationByHost.Count -gt 0) { $DataLocationByHost[([uri]$RowUrl).Host] } else { $null })
            groupId                 = $GroupId
            hubSiteId               = $HubSiteId
            hubSiteName             = $null
            externalSharing         = switch ([string]$Row.ExternalSharing) { 'On' { $true } 'Off' { $false } default { $null } }
            sensitivityLabel        = $(if ($Row.SensitivityLabel) { [string]$Row.SensitivityLabel } else { $null })
            teamsChannelType        = switch ([string]$Row.ChannelType) { '1' { 'Private' } '2' { 'Shared' } default { $null } }
            restrictedFromOrgSearch = switch ([string]$Row.'RestrictContentOrgWideSearch.value') { '' { $null } '0' { $false } default { $true } }
            blockDownload           = switch ([string]$Row.'BlockDownloadPolicy.value') { '' { $null } '0' { $false } default { $true } }
            conditionalAccessPolicy = switch ([string]$Row.ConditionalAccessPolicy) {
                '0' { 'Full access' }
                '1' { 'Limited, web-only access' }
                '2' { 'Blocked' }
                '3' { 'Authentication context' }
                default { $null }
            }
            # Group sites are filled from the group's owners below; channel sites have no single owner
            ownerStatus             = $(if ($GroupId -or ([string]$Row.TemplateName).StartsWith('TEAMCHANNEL')) { $null } elseif ($OwnerEmail) { 'Has owner' } else { 'No owner' })
            groupOwners             = $null
            # Counts from the last sharing links scan; empty until one has run
            anonymousLinkCount      = $null
            internalLinkCount       = $null
            externalLinkCount       = $null
            AutoMapUrl      = ''
        }

        if ($IncludeArchive -and -not [string]::IsNullOrWhiteSpace($ListingItem.webUrl)) {
            $ArchiveFields = $null
            if ($ArchiveByUrl.TryGetValue($ListingItem.webUrl.TrimEnd('/').ToLowerInvariant(), [ref]$ArchiveFields)) {
                $ListingItem | Add-Member -NotePropertyMembers ([ordered]@{
                        archivedFileDiskUsedBytes = $ArchiveFields.archivedFileDiskUsedBytes
                        allowFileArchive          = $ArchiveFields.allowFileArchive
                    }) -Force
            }
        }

        [void]$SiteListing.Add($ListingItem)

        $UsageRows.Add([PSCustomObject]@{
                id                      = $SiteGuid
                siteId                  = $SiteGuid
                ownerDisplayName        = $OwnerName
                ownerPrincipalName      = $OwnerEmail
                lastActivityDate        = $Row.LastActivityOn
                fileCount               = $Row.NumOfFiles
                storageUsedInBytes      = $Row.StorageUsed
                storageAllocatedInBytes = $Row.StorageQuotaBytes
                rootWebTemplate         = ConvertTo-SPOUsageRootWebTemplate -TemplateName ([string]$Row.TemplateName)
                reportRefreshDate       = $ReportRefreshDate
                pageViews               = $(if ($Row.PageViews -is [int64]) { $Row.PageViews } else { $null })
                pagesVisited            = $(if ($Row.PagesVisited -is [int64]) { $Row.PagesVisited } else { $null })
                # Filled by the cache collector, which carries the month-start storage forward
                monthStartDate                 = $null
                monthStartStorageBytes         = $null
                previousMonthStartDate         = $null
                previousMonthStartStorageBytes = $null
                storageGrowthInBytes           = $null
                storageGrowthSince             = $null
            })
    }

    $NameBySiteId = [System.Collections.Generic.Dictionary[string, string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($Site in $SiteListing) { $NameBySiteId[[string]$Site.sharepointIds.siteId] = $Site.displayName }
    foreach ($Site in $SiteListing) {
        if (-not $Site.hubSiteId) { continue }
        $HubName = $null
        if ($NameBySiteId.TryGetValue($Site.hubSiteId, [ref]$HubName)) { $Site.hubSiteName = $HubName }
    }
    $NameBySiteId = $null

    $GroupIds = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($Site in $SiteListing) { if ($Site.groupId) { [void]$GroupIds.Add($Site.groupId) } }
    if ($GroupIds.Count -gt 0) {
        $OwnersByGroupId = $null
        try {
            # One paged read of every Microsoft 365 group is far cheaper than a request per group site.
            # ponytail: $expand returns at most 20 owners per group; page a group's owners if more ever matter.
            # -ErrorAction Stop: a failed read must not leave every group looking deleted
            $Found = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::OrdinalIgnoreCase)
            New-GraphGetRequest -uri "https://graph.microsoft.com/v1.0/groups?`$filter=groupTypes/any(c:c eq 'Unified')&`$select=id&`$expand=owners(`$select=userPrincipalName,accountEnabled)&`$top=999" -tenantid $TenantFilter -AsApp $true -Stream -ErrorAction Stop | & { process {
                    if (-not $_.id -or -not $GroupIds.Contains([string]$_.id)) { return }
                    # Keep each group's status and owner names, not its owner objects
                    $Count = 0
                    $Enabled = 0
                    $Names = foreach ($Owner in $_.owners) {
                        $Count++
                        if ($Owner.accountEnabled -ne $false) { $Enabled++ }
                        if ($Owner.userPrincipalName) { $Owner.userPrincipalName }
                    }
                    $Status = if ($Count -eq 0) { 'No owner' } elseif ($Enabled -eq 0) { 'No active owner' } else { 'Has owner' }
                    $Found[[string]$_.id] = [string[]]@($Status, (@($Names) -join ','))
                } }
            $OwnersByGroupId = $Found
            # A site whose group no longer exists has no owner
            foreach ($GroupId in $GroupIds) { if (-not $OwnersByGroupId.ContainsKey($GroupId)) { $OwnersByGroupId[$GroupId] = [string[]]@('No owner', '') } }
        } catch {
            Write-LogMessage -API $LogApi -tenant $TenantFilter -message "SharePoint site group owners skipped: $($_.Exception.Message)" -sev Warning -LogData (Get-CippException -Exception $_)
        }
        foreach ($Site in $SiteListing) {
            $Owners = $null
            if (-not $Site.groupId -or $null -eq $OwnersByGroupId -or -not $OwnersByGroupId.TryGetValue($Site.groupId, [ref]$Owners)) { continue }
            $Site.ownerStatus = $Owners[0]
            $Site.groupOwners = $Owners[1]
        }
        $OwnersByGroupId = $null
    }

    try {
        $StateTable = Get-CippTable -tablename 'CippSharingLinksState'
        # The sharing scan keys its rows on the default domain; the live path may be called with a tenant id
        $SafeTenant = ConvertTo-CIPPODataFilterValue -Value ($Tenant.defaultDomainName ?? $TenantFilter) -Type String
        $Summary = Get-CIPPAzDataTableEntity @StateTable -Filter "PartitionKey eq '$SafeTenant' and RowKey eq 'summary'" -Property @('PartitionKey', 'RowKey', 'AnonymousLinkCount')
        # A summary from before per-site counts existed has no per-site rows to read yet
        if ($Summary -and $null -ne $Summary.AnonymousLinkCount) {
            $LinkCountsBySite = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::OrdinalIgnoreCase)
            foreach ($Counts in Get-CIPPAzDataTableEntity @StateTable -Filter "PartitionKey eq '$SafeTenant' and RowKey ge 'sitelinks-' and RowKey lt 'sitelinks.'" -Property @('PartitionKey', 'RowKey', 'SiteId', 'AnonymousLinkCount', 'InternalLinkCount', 'ExternalLinkCount')) {
                $LinkCountsBySite[[string]$Counts.SiteId] = $Counts
            }
            foreach ($Site in $SiteListing) {
                $Counts = $null
                [void]$LinkCountsBySite.TryGetValue([string]$Site.sharepointIds.siteId, [ref]$Counts)
                $Site.anonymousLinkCount = [int]$Counts.AnonymousLinkCount
                $Site.internalLinkCount = [int]$Counts.InternalLinkCount
                $Site.externalLinkCount = [int]$Counts.ExternalLinkCount
            }
        }
    } catch {
        Write-LogMessage -API $LogApi -tenant $TenantFilter -message "SharePoint site sharing link counts skipped: $($_.Exception.Message)" -sev Warning -LogData (Get-CippException -Exception $_)
    }
    # The rows are built: free the source enumerations before the per-site lists pass.
    $AdminRows = $GraphBulk = $SitesResponse = $GraphBySiteId = $GraphByWebUrl = $ArchiveByUrl = $null

    $RequestId = 0
    $ListRequests = @(foreach ($Site in $SiteListing) {
            if (-not $Site.sharepointIds.siteId) { continue }
            @{
                id     = $RequestId++
                method = 'GET'
                url    = "sites/$($Site.sharepointIds.siteId)/lists?`$select=id,list,parentReference"
            }
        })

    $ListIdBySiteKey = @{}
    try {
        # In chunks, so every site's list catalogue is never held at once
        for ($Index = 0; $Index -lt $ListRequests.Count; $Index += 1000) {
            $Chunk = $ListRequests[$Index..([Math]::Min($Index + 999, $ListRequests.Count - 1))]
            foreach ($Response in New-GraphBulkRequest -tenantid $TenantFilter -scope 'https://graph.microsoft.com/.default' -Requests $Chunk -asapp $true) {
                foreach ($List in $Response.body.value) {
                    if ($List.list.template -ne 'DocumentLibrary') { continue }
                    $ParentSiteId = $List.parentReference.siteId
                    if (-not $ParentSiteId) { continue }
                    foreach ($Key in ([string]$ParentSiteId -split ',')) {
                        if ($Key -and -not $ListIdBySiteKey.ContainsKey($Key)) { $ListIdBySiteKey[$Key] = $List.id }
                    }
                }
            }
        }
    } catch {
        Write-LogMessage -Message "Error getting auto map urls for SharePoint site usage: $($_.Exception.Message)" -Sev 'Error' -tenant $TenantFilter -API $LogApi -LogData (Get-CippException -Exception $_)
    }

    foreach ($Site in $SiteListing) {
        $SiteKey = [string]$Site.sharepointIds.siteId
        $ListId = if ($SiteKey) { $ListIdBySiteKey[$SiteKey] } else { $null }
        if (-not $ListId) { continue }
        $Site.AutoMapUrl = "tenantId=$($TenantId)&webId={$($Site.sharepointIds.webId)}&siteid={$($Site.sharepointIds.siteId)}&webUrl=$($Site.webUrl)&listId={$ListId}"
    }

    return [PSCustomObject]@{
        SiteListing = $SiteListing
        UsageRows   = $UsageRows
    }
}
