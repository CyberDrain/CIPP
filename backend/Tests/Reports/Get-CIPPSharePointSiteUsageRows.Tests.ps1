# Pester tests for Get-CIPPSharePointSiteUsageRows: the requests it sends, the document library lookup and the site archive state.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Get-CIPPSharePointSiteUsageRows.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/ConvertTo-SPOUsageRootWebTemplate.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/ConvertTo-CIPPSharePointSiteUsagePayload.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/New-CIPPSPOAdminListViewXml.ps1')

    $script:SiteIds = @(0..2 | ForEach-Object { '00000000-0000-0000-0000-{0:d12}' -f $_ })

    function Get-Tenants { param($TenantFilter) [pscustomobject]@{ customerId = 'tenant-guid' } }
    function Get-SharePointAdminLink {
        param($Public, $tenantFilter, $SiteUrl)
        $Name = if ($SiteUrl -like 'https://contosoeur.*') { 'contosoeur' } else { 'contoso' }
        [pscustomobject]@{ AdminUrl = "https://$Name-admin.sharepoint.com" }
    }
    function Write-LogMessage { param($Message, $Sev, $tenant, $API, $LogData) }
    function Get-CippException { param($Exception) }
    function New-GraphGetRequest {
        [CmdletBinding()]
        param($uri, $tenantid, $AsApp, [switch]$Stream)
        $script:OwnerUrls = @($script:OwnerUrls) + $uri
        if ($script:GroupsFail) { throw 'Graph unavailable' }
        foreach ($GroupId in $script:GroupOwners.Keys) { [pscustomobject]@{ id = $GroupId; owners = @($script:GroupOwners[$GroupId]) } }
        [pscustomobject]@{ id = 'unrelated-group'; owners = @() }
    }
    function Get-CippTable { param($tablename) @{ TableName = $tablename } }
    function ConvertTo-CIPPODataFilterValue { param($Value, $Type) [string]$Value }
    function Get-CIPPAzDataTableEntity {
        param($TableName, $Filter, $Property)
        if ($Filter -like "*RowKey eq 'summary'*") { return $script:SharingSummary }
        if ($Filter -like '*sitelinks-*') { return $script:SiteLinkRows }
    }
    function Get-CIPPSPOAdminListData {
        param($TenantFilter, $AdminUrl, $Type, $RowLimit, $ViewFields)
        $script:AdminCall = @{ RowLimit = $RowLimit; ViewFields = $ViewFields }
        $script:AdminUrlsCalled.Add($AdminUrl)
        if ($AdminUrl -eq 'https://contosoeur-admin.sharepoint.com') {
            return [pscustomobject]@{ SiteId = "{$script:GeoSiteId}"; SiteUrl = 'https://contosoeur.sharepoint.com/sites/Paris'; Title = 'Paris'; TemplateName = 'GROUP#0'; StorageUsed = 1 }
        }
        foreach ($Id in $script:SiteIds) {
            $Row = [pscustomobject]@{ SiteId = "{$Id}"; SiteUrl = "https://contoso.sharepoint.com/sites/$Id"; Title = $Id; TemplateName = 'GROUP#0'; StorageUsed = 1 }
            if ($null -ne $script:ArchiveStatus) { $Row | Add-Member -NotePropertyName 'ArchiveStatus' -NotePropertyValue $script:ArchiveStatus }
            if ($script:ExtraFields) { $Row | Add-Member -NotePropertyMembers $script:ExtraFields -Force }
            $Row
        }
    }
    function New-GraphBulkRequest {
        param($tenantid, $Requests, $asapp, $scope)
        $Requests = @($Requests)
        $script:BulkUrls.AddRange([string[]]@($Requests.url))
        if ($Requests[0].url -like 'sites/getAllSites*') {
            $Sites = @(
                foreach ($Id in $script:SiteIds) {
                    [pscustomobject]@{ id = "contoso.sharepoint.com,$Id,web-$Id"; webUrl = "https://contoso.sharepoint.com/sites/$Id"; sharepointIds = [pscustomobject]@{ siteId = $Id; webId = "web-$Id" } }
                }
                if ($script:MultiGeo) {
                    [pscustomobject]@{ id = "contosoeur.sharepoint.com,$script:GeoSiteId,web-geo"; webUrl = 'https://contosoeur.sharepoint.com/sites/Paris'; sharepointIds = [pscustomobject]@{ siteId = $script:GeoSiteId; webId = 'web-geo' }; siteCollection = [pscustomobject]@{ dataLocationCode = 'EUR' } }
                    [pscustomobject]@{ id = 'contoso-my.sharepoint.com,x,y'; webUrl = 'https://contoso-my.sharepoint.com'; sharepointIds = [pscustomobject]@{ siteId = '00000000-0000-0000-0000-00000000aaaa'; webId = 'y' } }
                }
            )
            return [pscustomobject]@{ id = 'listAllSites'; status = 200; body = [pscustomobject]@{ value = @($Sites) } }
        }
        $script:ListBulkSizes.Add($Requests.Count)
        foreach ($Request in $Requests) {
            $Id = ($Request.url -split '/')[1]
            $Template = if ($Id -eq $script:SiteIds[0]) { 'GenericList' } else { 'DocumentLibrary' }
            [pscustomobject]@{ id = $Request.id; status = 200; body = [pscustomobject]@{ value = @(
                        [pscustomobject]@{ id = "list-$Id"; list = [pscustomobject]@{ template = $Template }; parentReference = [pscustomobject]@{ siteId = "contoso.sharepoint.com,$Id,web-$Id" } }
                    )
                }
            }
        }
    }
}

Describe 'Get-CIPPSharePointSiteUsageRows' {
    BeforeEach {
        $script:BulkUrls = [System.Collections.Generic.List[string]]::new()
        $script:ListBulkSizes = [System.Collections.Generic.List[int]]::new()
        $script:ArchiveStatus = $null
        $script:ExtraFields = $null
        $script:GroupOwners = @{}
        $script:SharingSummary = $null
        $script:SiteLinkRows = @()
        $script:OwnerUrls = @()
        $script:GroupsFail = $false
        $script:AdminUrlsCalled = [System.Collections.Generic.List[string]]::new()
        $script:MultiGeo = $false
        $script:GeoSiteId = '00000000-0000-0000-0000-00000000eeee'
    }

    It 'reads only the primary admin centre on a single-geo tenant' {
        $Built = Get-CIPPSharePointSiteUsageRows -TenantFilter 'contoso.onmicrosoft.com'

        $script:AdminUrlsCalled | Should -Be @('https://contoso-admin.sharepoint.com')
        @($Built.SiteListing).Count | Should -Be 3
        @($Built.SiteListing.dataLocation | Where-Object { $_ }) | Should -BeNullOrEmpty
    }

    It 'reads each geo admin centre once and tags sites with their data location' {
        $script:MultiGeo = $true
        $Built = Get-CIPPSharePointSiteUsageRows -TenantFilter 'contoso.onmicrosoft.com'

        $script:AdminUrlsCalled | Sort-Object | Should -Be @('https://contoso-admin.sharepoint.com', 'https://contosoeur-admin.sharepoint.com')
        $Geo = @($Built.SiteListing | Where-Object { $_.webUrl -eq 'https://contosoeur.sharepoint.com/sites/Paris' })
        $Geo.Count | Should -Be 1
        $Geo[0].dataLocation | Should -Be 'EUR'
        $Geo[0].sharepointIds.webId | Should -Be 'web-geo'
        @($Built.SiteListing).Count | Should -Be 4
    }

    It 'requests only the fields it reads' {
        $null = Get-CIPPSharePointSiteUsageRows -TenantFilter 'contoso.onmicrosoft.com'

        $script:AdminCall.RowLimit | Should -Be 5000
        $script:AdminCall.ViewFields | Should -Contain 'GroupId'
        { New-CIPPSPOAdminListViewXml -ViewFields $script:AdminCall.ViewFields } | Should -Not -Throw
        $script:AdminCall.ViewFields | Should -Contain 'StorageQuota'
        $script:BulkUrls[0] | Should -Match '\$select=id,createdDateTime,displayName,isPersonalSite,webUrl,sharepointIds,siteCollection&'
        @($script:BulkUrls | Where-Object { $_ -like '*/lists?*' }).Count | Should -Be 3
        $script:BulkUrls[1] | Should -Match '/lists\?\$select=id,list,parentReference$'
    }

    It 'builds an auto map URL only for sites with a document library' {
        $Built = Get-CIPPSharePointSiteUsageRows -TenantFilter 'contoso.onmicrosoft.com'
        $BySite = @{}
        foreach ($Site in $Built.SiteListing) { $BySite[$Site.sharepointIds.siteId] = $Site }

        $BySite[$script:SiteIds[0]].AutoMapUrl | Should -Be ''
        $BySite[$script:SiteIds[2]].AutoMapUrl | Should -Be "tenantId=tenant-guid&webId={web-$($script:SiteIds[2])}&siteid={$($script:SiteIds[2])}&webUrl=https://contoso.sharepoint.com/sites/$($script:SiteIds[2])&listId={list-$($script:SiteIds[2])}"
    }

    It 'reads the document libraries in chunks and still maps every site' {
        $script:SiteIds = @(0..2000 | ForEach-Object { '00000000-0000-0000-0000-{0:d12}' -f $_ })
        try {
            $Built = Get-CIPPSharePointSiteUsageRows -TenantFilter 'contoso.onmicrosoft.com'
        } finally {
            $script:SiteIds = @(0..2 | ForEach-Object { '00000000-0000-0000-0000-{0:d12}' -f $_ })
        }

        @($script:BulkUrls | Where-Object { $_ -like '*/lists?*' }).Count | Should -Be 2001
        $script:ListBulkSizes | Should -Be @(1000, 1000, 1)
        @($Built.SiteListing | Where-Object { $_.AutoMapUrl -like '*listId=*' }).Count | Should -Be 2000
        @($Built.SiteListing)[2000].AutoMapUrl | Should -BeLike '*listId={list-00000000-0000-0000-0000-000000002000}'
    }

    It 'asks SharePoint admin for the site archive state with fields it accepts' {
        $null = Get-CIPPSharePointSiteUsageRows -TenantFilter 'contoso.onmicrosoft.com'

        $script:AdminCall.ViewFields | Should -Contain 'ArchiveStatus'
        { New-CIPPSPOAdminListViewXml -ViewFields $script:AdminCall.ViewFields } | Should -Not -Throw
    }

    It 'gives a site whose archive state is <Raw> the state <Expected>' -ForEach @(
        @{ Raw = 'None'; Expected = 'active' }
        @{ Raw = 'NotArchived'; Expected = 'active' }
        @{ Raw = ''; Expected = 'active' }
        @{ Raw = 'RecentlyArchived'; Expected = 'archived' }
        @{ Raw = 'FullyArchived'; Expected = 'archived' }
        @{ Raw = 'fullyArchived'; Expected = 'archived' }
        @{ Raw = 'Reactivating'; Expected = 'reactivating' }
        @{ Raw = 'Pending'; Expected = 'unknown' }
    ) {
        $script:ArchiveStatus = $Raw
        $Built = Get-CIPPSharePointSiteUsageRows -TenantFilter 'contoso.onmicrosoft.com'

        @($Built.SiteListing)[0].archiveStatus | Should -BeExactly $Expected
    }

    It 'maps the site settings and page views from the admin list' {
        $script:ExtraFields = @{
            GroupId                              = '{9B8E2944-2021-4EEA-9CEF-7B70A8ACB746}'
            HubSiteId                            = "{$($script:SiteIds[1].ToUpperInvariant())}"
            ExternalSharing                      = 'On'
            SensitivityLabel                     = 'Confidential'
            ChannelType                          = '1'
            'RestrictContentOrgWideSearch.value' = '1'
            'BlockDownloadPolicy.value'          = '0'
            ConditionalAccessPolicy              = '1'
            PageViews                            = [int64]5
            PagesVisited                         = ''
        }
        $Built = Get-CIPPSharePointSiteUsageRows -TenantFilter 'contoso.onmicrosoft.com'
        $Site = @($Built.SiteListing)[0]
        $Usage = @($Built.UsageRows)[0]

        $Site.groupId | Should -BeExactly '9b8e2944-2021-4eea-9cef-7b70a8acb746'
        $Site.hubSiteId | Should -BeExactly $script:SiteIds[1]
        $Site.hubSiteName | Should -BeExactly $script:SiteIds[1]
        $Site.externalSharing | Should -BeTrue
        $Site.sensitivityLabel | Should -BeExactly 'Confidential'
        $Site.teamsChannelType | Should -BeExactly 'Private'
        $Site.restrictedFromOrgSearch | Should -BeTrue
        $Site.blockDownload | Should -BeFalse
        $Site.conditionalAccessPolicy | Should -BeExactly 'Limited, web-only access'
        $Usage.pageViews | Should -Be 5
        $Usage.pagesVisited | Should -BeNullOrEmpty
    }

    It 'leaves the group and hub empty when the admin list returns an empty GUID' {
        $script:ExtraFields = @{ GroupId = '{00000000-0000-0000-0000-000000000000}'; HubSiteId = '{00000000-0000-0000-0000-000000000000}'; ExternalSharing = 'Off' }
        $Site = @((Get-CIPPSharePointSiteUsageRows -TenantFilter 'contoso.onmicrosoft.com').SiteListing)[0]

        $Site.groupId | Should -BeNullOrEmpty
        $Site.hubSiteId | Should -BeNullOrEmpty
        $Site.hubSiteName | Should -BeNullOrEmpty
        $Site.externalSharing | Should -BeFalse
        $Site.teamsChannelType | Should -BeNullOrEmpty
    }

    It 'gives a group site the owner status <Expected> when its owners are <Case>' -ForEach @(
        @{ Case = 'enabled and disabled'; Owners = @(@{ userPrincipalName = 'a@contoso.com'; accountEnabled = $false }, @{ userPrincipalName = 'b@contoso.com'; accountEnabled = $true }); Expected = 'Has owner'; Csv = 'a@contoso.com,b@contoso.com' }
        @{ Case = 'all disabled'; Owners = @(@{ userPrincipalName = 'a@contoso.com'; accountEnabled = $false }); Expected = 'No active owner'; Csv = 'a@contoso.com' }
        @{ Case = 'none'; Owners = @(); Expected = 'No owner'; Csv = '' }
        @{ Case = 'a deleted group'; Owners = $null; Expected = 'No owner'; Csv = '' }
    ) {
        $GroupId = '9b8e2944-2021-4eea-9cef-7b70a8acb746'
        $script:ExtraFields = @{ GroupId = "{$GroupId}"; SiteOwnerEmail = '' }
        if ($null -ne $Owners) { $script:GroupOwners[$GroupId] = @($Owners | ForEach-Object { [pscustomobject]$_ }) }
        $Site = @((Get-CIPPSharePointSiteUsageRows -TenantFilter 'contoso.onmicrosoft.com').SiteListing)[0]

        $Site.ownerStatus | Should -BeExactly $Expected
        $Site.groupOwners | Should -BeExactly $Csv
        @($script:OwnerUrls).Count | Should -Be 1
        $script:OwnerUrls[0] | Should -BeLike '*groups?$filter=groupTypes/any(c:c eq ''Unified'')&$select=id&$expand=owners($select=userPrincipalName,accountEnabled)*'
    }

    It 'leaves the owner status of group sites empty when the groups cannot be read' {
        $script:GroupsFail = $true
        $script:ExtraFields = @{ GroupId = '{9b8e2944-2021-4eea-9cef-7b70a8acb746}'; SiteOwnerEmail = '' }
        $Site = @((Get-CIPPSharePointSiteUsageRows -TenantFilter 'contoso.onmicrosoft.com').SiteListing)[0]

        $Site.ownerStatus | Should -BeNullOrEmpty
        $Site.groupOwners | Should -BeNullOrEmpty
    }

    It 'uses the site owner email for a site with no group, and leaves channel sites unrated' {
        $script:ExtraFields = @{ SiteOwnerEmail = 'owner@contoso.com' }
        @((Get-CIPPSharePointSiteUsageRows -TenantFilter 'contoso.onmicrosoft.com').SiteListing)[0].ownerStatus | Should -BeExactly 'Has owner'
        $script:OwnerUrls | Should -BeNullOrEmpty

        $script:ExtraFields = @{ SiteOwnerEmail = '' }
        @((Get-CIPPSharePointSiteUsageRows -TenantFilter 'contoso.onmicrosoft.com').SiteListing)[0].ownerStatus | Should -BeExactly 'No owner'

        $script:ExtraFields = @{ SiteOwnerEmail = ''; TemplateName = 'TEAMCHANNEL#1' }
        @((Get-CIPPSharePointSiteUsageRows -TenantFilter 'contoso.onmicrosoft.com').SiteListing)[0].ownerStatus | Should -BeNullOrEmpty
    }

    It 'leaves the link counts empty when no sharing scan has run' {
        $Site = @((Get-CIPPSharePointSiteUsageRows -TenantFilter 'contoso.onmicrosoft.com').SiteListing)[0]

        $Site.anonymousLinkCount | Should -BeNullOrEmpty
        $Site.externalLinkCount | Should -BeNullOrEmpty
    }

    It 'leaves the link counts empty when the last sharing scan predates per-site counts' {
        $script:SharingSummary = [pscustomobject]@{ PartitionKey = 'contoso.onmicrosoft.com'; RowKey = 'summary' }
        $Site = @((Get-CIPPSharePointSiteUsageRows -TenantFilter 'contoso.onmicrosoft.com').SiteListing)[0]

        $Site.anonymousLinkCount | Should -BeNullOrEmpty
    }

    It 'adds the last sharing scan''s link counts, with zero for sites that had none' {
        $script:SharingSummary = [pscustomobject]@{ PartitionKey = 'contoso.onmicrosoft.com'; RowKey = 'summary'; AnonymousLinkCount = 3 }
        $script:SiteLinkRows = @([pscustomobject]@{ SiteId = $script:SiteIds[1].ToUpperInvariant(); AnonymousLinkCount = 3; InternalLinkCount = 2; ExternalLinkCount = 1 })
        $Sites = @((Get-CIPPSharePointSiteUsageRows -TenantFilter 'contoso.onmicrosoft.com').SiteListing)

        $Sites[1].anonymousLinkCount | Should -Be 3
        $Sites[1].internalLinkCount | Should -Be 2
        $Sites[1].externalLinkCount | Should -Be 1
        $Sites[0].anonymousLinkCount | Should -BeExactly 0
    }

    It 'treats a site with no archive state as active' {
        $Built = Get-CIPPSharePointSiteUsageRows -TenantFilter 'contoso.onmicrosoft.com'

        @($Built.SiteListing)[0].archiveStatus | Should -BeExactly 'active'
    }
}

Describe 'ConvertTo-CIPPSharePointSiteUsagePayload' {
    It 'passes the site archive state through to the row' {
        $Site = [pscustomobject]@{ sharepointIds = [pscustomobject]@{ siteId = 'site-1' }; webUrl = 'https://c/s1'; archiveStatus = 'archived' }

        (ConvertTo-CIPPSharePointSiteUsagePayload -Site $Site).archiveStatus | Should -BeExactly 'archived'
    }

    It 'leaves the archive state empty for a site cached before it was collected' {
        $Site = [pscustomobject]@{ sharepointIds = [pscustomobject]@{ siteId = 'site-1' }; webUrl = 'https://c/s1' }
        $Row = ConvertTo-CIPPSharePointSiteUsagePayload -Site $Site

        $Row.PSObject.Properties['archiveStatus'] | Should -Not -BeNullOrEmpty
        $Row.archiveStatus | Should -BeNullOrEmpty
    }
}
