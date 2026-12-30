---
description: Review SharePoint sites and usage
---

# SharePoint

This page lists the SharePoint sites in the selected tenant, with the storage each one is consuming, the number of files it holds, and when it was last used. The list includes Teams channel sites, the separate sites Teams creates for private and shared channels, alongside the tenant's other sites. From here you can manage who has access to a site, change its sharing and storage settings, clean up old file versions, work through its recycle bin, and delete sites you no longer need.

{% hint style="warning" %}
The activity, file count and storage figures come from SharePoint's admin site data rather than from Microsoft's usage reporting, so they are not tied to a report Microsoft compiles on a schedule. In live mode the figures are current as of the request; in cached mode they are as current as the last sync. The **Report Refresh Date** column tells you when the figures on that row were read.

If activity, storage and file count are blank for every site, the site list itself is still complete, and CIPP shows a notice above the table: the usage merge failed, SharePoint admin access is partial, or the cache predates a successful sync. Sync the report, or switch to live data, and check SharePoint admin access for the tenant if the problem persists.
{% endhint %}

## Tenant Storage

A storage bar above the table shows how much of the tenant's overall SharePoint storage pool is in use, with **Used**, **Free**, and **Quota** figures alongside. When the tenant has used more than its quota, the **Free** figure is replaced by an **Over quota by** figure, shown in red. On a Multi-Geo tenant, the used storage of each geo location is listed as well. These figures come from the tenant's quota in SharePoint rather than from usage reporting, so they are unaffected by report anonymisation. The bar follows the page's switch between live and cached data: in live mode the figures are read from SharePoint when the page loads, and in cached mode they are as current as the last sync. Syncing the report or refreshing the table updates the bar as well. The bar appears for a single tenant when you have SharePoint administration read access; if the quota cannot be read, it is replaced with a note that tenant storage usage is unavailable.

With All Tenants selected, the bar is replaced by a **Tenant Storage** table with one row per tenant, sorted with the fullest pool first. The columns are **Tenant**, **% of Quota**, **Storage Used In Gigabytes**, **Storage Free In Gigabytes**, **Storage Allocated In Gigabytes**, and **Geo Locations**.

## Action Buttons

{% content-ref url="add-site.md" %}
[add-site.md](add-site.md)
{% endcontent-ref %}

{% content-ref url="bulk-add-site.md" %}
[bulk-add-site.md](bulk-add-site.md)
{% endcontent-ref %}

## Table Details

| Column                        | Description                                                                              |
| ----------------------------- | ---------------------------------------------------------------------------------------- |
| Libraries                     | The site's top-level document libraries, reached through a **View libraries** button.    |
| Display Name                  | The name of the site.                                                                    |
| Created Date Time             | When the site was created.                                                               |
| Owner Principal Name          | The user recorded as the site's owner.                                                   |
| Last Activity Date            | The last date any activity was recorded on the site. Blank when there has been none.     |
| File Count                    | The number of files stored across the site.                                              |
| Storage Used In Gigabytes     | How much storage the site is using, rounded to two decimal places.                       |
| Storage Allocated In Gigabytes | The storage quota allocated to the site, rounded to two decimal places.                  |
| Owner Status                  | **Has owner**; **No owner** when nobody owns the site, its Microsoft 365 group has no owners, or the group has been deleted; or **No active owner** when every owner of the site's group has a disabled account. Blank for Teams private and shared channel sites. The **Without an active owner** filter lists the sites that need a new owner. |
| Anonymous Link Count          | The number of "Anyone" links on the site, as of the last sync on the [sharing report](../reports/sharing-report.md). A sharing report sync shows here after the next sync of this page. Blank until the sharing report has been synced. |
| Storage Growth In Gigabytes   | How much the site's storage has grown (or shrunk, when negative) since the start of the previous month. Blank until the site has been collected in two different months, and in live mode. |
| Report Refresh Date           | When CIPP read the usage figures on this row: the request time in live mode, or the last sync time in cached mode. |
| Web Url                       | The address of the site.                                                                 |

The site settings below are shown in the Extended Info flyout, and you can add any of them to the table as columns.

| Field                      | Description                                                                                                  |
| -------------------------- | ------------------------------------------------------------------------------------------------------------ |
| Group Owners               | The owners of the site's Microsoft 365 group.                                                                |
| Internal / External Link Count | Sharing links on the site shared within the organisation, and links or direct grants shared with people outside it, as of the last sharing report sync. |
| Hub Site Name              | The hub site the site belongs to. N/A when it is not part of a hub.                                          |
| Teams Channel Type         | **Private** or **Shared** for the site behind a Teams private or shared channel. N/A for other sites.        |
| External Sharing           | Whether the site allows sharing with people outside the organisation.                                        |
| Sensitivity Label          | The sensitivity label applied to the site. N/A when it has none.                                             |
| Conditional Access Policy  | The site's access control for unmanaged devices: **Full access**, **Limited, web-only access**, **Blocked** or **Authentication context**. |
| Block Download             | Whether the site blocks downloads, so files can only be viewed in the browser.                               |
| Restricted From Org Search | Whether Restricted Content Discovery is on, which keeps the site out of organisation-wide search and Copilot results for people who have not used it. |
| Page Views / Pages Visited | Page views on the site, and the number of distinct pages viewed, as shown in the SharePoint admin center.    |
| Storage Growth Since       | The date the **Storage Growth In Gigabytes** figure is measured from.                                        |

The table also has a **Group Id** column for sites connected to a Microsoft 365 group.

The Extended Info flyout also lists the site's members, showing each person's name, email address, the site group they belong to, whether they are a guest, and whether they are a site administrator.

## Libraries

The **Libraries** column opens a dialog listing the site's top-level document libraries, sorted by storage used.

| Column          | Description                                                                                                                                                             |
| --------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| Display Name    | The library's name.                                                                                                                                                    |
| Site Type       | The kind of library, for example Document library or Site pages.                                                                                                       |
| File Count      | The number of files stored in the library.                                                                                                                             |
| Storage Used    | How much storage the library is using.                                                                                                                                 |
| Version size (est.) | An estimate of the storage taken up by old file versions, worked out by subtracting the library's current file and metadata size from its total size. Shown as a raw byte count rather than a formatted size. |
| % of Site       | The library's storage as a percentage of the site's total storage used.                                                                                                |
| Web Url         | The address of the library.                                                                                                                                            |

<table><thead><tr><th>Action</th><th>Description</th><th data-type="checkbox">Bulk Action Available</th></tr></thead><tbody><tr><td>Open library</td><td>Opens the library in SharePoint, in a new browser tab.</td><td>false</td></tr></tbody></table>

## Table Actions

<table><thead><tr><th>Action</th><th>Description</th><th data-type="checkbox">Bulk Action Available</th></tr></thead><tbody><tr><td>Add Member</td><td>Adds one or more users to the site and puts them in the site role you choose: <strong>Members</strong>, <strong>Owners</strong> or <strong>Visitors</strong>. Each user is added separately, so one that cannot be added does not stop the rest, and the results list the outcome for each person. Greyed out unless you have SharePoint site write access.</td><td>true</td></tr><tr><td>Remove Member</td><td>Removes a user from one of the site's roles. The picker lists the site's current owners, members, and visitors, so you can see which role each person holds before removing them. Greyed out unless you have SharePoint site write access.</td><td>true</td></tr><tr><td>Remove User From Site</td><td>Removes a user from the entire site at once, covering every site group and every direct permission grant they hold. Sharing links they have already received are not revoked by this. Greyed out unless you have SharePoint site write access.</td><td>true</td></tr><tr><td>Revoke Sharing Links</td><td>Revokes sharing links across the whole site in one go. You choose the scope: anonymous links only, anonymous links plus external user shares, or all sharing links including internal ones. This works from the sharing report data, so links created since the last sharing sync are not covered; run a sync from <a data-mention href="../reports/sharing-report.md">sharing-report.md</a> first for full coverage. Greyed out unless you have SharePoint site write access.</td><td>true</td></tr><tr><td>Edit Site</td><td>Opens the site's properties, prefilled with their current values, so you can change the site name, its external sharing capability, the default sharing link type and permission, any domain restrictions, anonymous link expiry, the lock state, storage limit and warning level, and the file version retention policy. Selecting multiple rows applies the same values to each site, except the site name, which can only be changed one site at a time. Some settings are not editable on a site connected to a Microsoft 365 group. When the first of several selected sites is connected to a group, those settings are hidden and stay as they are on every selected site. A site that is <strong>Read Only</strong> or <strong>No Access (site blocked)</strong> accepts a change to its lock state only: set the lock state to <strong>Unlocked</strong> and save, and any other changes you made at the same time are applied after the site unlocks. Other changes made while the site stays locked are skipped, and the result lists what was skipped. Greyed out unless you have SharePoint site write access.</td><td>true</td></tr><tr><td>Block Copilot ingesting this site</td><td>Turns on Restricted Content Discovery for the site, so Copilot no longer uses its content and it stops showing in organisation-wide search for people who have not used it recently. People who already have access can still open the site. The tenant needs a Microsoft 365 Copilot or SharePoint Advanced Management licence, and it can take Microsoft some time to apply the change on a large site. Greyed out unless you have SharePoint site write access.</td><td>true</td></tr><tr><td>Add Site Admin</td><td>Makes a user a site collection administrator, giving them full control of the site. Greyed out unless you have SharePoint site write access.</td><td>true</td></tr><tr><td>Remove Site Admin</td><td>Removes a user's site collection administrator rights. Greyed out unless you have SharePoint site write access.</td><td>true</td></tr><tr><td>Manage Permissions</td><td>Shows who has access to the site, or to one of its document libraries, and the permission level each user or group holds. From here you can grant a user or group a permission level, change or remove an existing assignment, stop a library inheriting the site's permissions so that it can hold its own, or restore inheritance. Viewing requires SharePoint site read access; making changes requires write access.</td><td>false</td></tr><tr><td>Check User Access</td><td>Answers whether a specific person can reach the site or one of its libraries, and by which routes. Group memberships are resolved, including nested groups, and each route is listed with what it grants. Because access can come from several routes at once, removing one does not necessarily remove access. Greyed out unless you have SharePoint site read access.</td><td>false</td></tr><tr><td>Delete Site</td><td>Deletes the selected site. Deleted sites can be restored from <a data-mention href="../deleted-sites.md">deleted-sites.md</a> for 93 days, after which they are permanently removed. For a site connected to a Microsoft 365 group, including any Teams site, the group's other resources are kept for only 30 days, so restoring after that returns the site but not the Team, its mailbox, or its Planner. Greyed out unless you have SharePoint site write access, and always greyed out for sites SharePoint will not let you delete this way: the tenant admin site, the My Site host, search and compliance centres, the app catalogue, the root site, the content type hub, and Team channel sites, which are removed by deleting the channel in Teams.</td><td>true</td></tr><tr><td>Configure Version Cleanup…</td><td>Starts a background job that trims old file versions to reclaim storage. You choose the mode: <strong>Older than X days</strong> removes versions older than a set number of days, on a slider running from 30 to 365 days; <strong>More than X versions</strong> keeps only the newest major versions, with a second slider for how many of those majors keep their minor versions; and <strong>Sync policy</strong> trims existing version history to match the site's own version policy. Picking <strong>Sync policy</strong> against a single site shows that site's current policy first, so you can see what will be applied. The job only trims history, it never changes the policy itself. Greyed out unless you have SharePoint site write access.</td><td>true</td></tr><tr><td>Recycle Bin</td><td>Opens the site's recycle bin, where you can restore deleted items or delete them permanently (see <a href="#recycle-bin">Recycle Bin</a> below). Greyed out unless you have SharePoint site recycle bin read access.</td><td>false</td></tr><tr><td>Check Cleanup Job Status</td><td>Shows the progress of the site's file version cleanup job, including how many lists, files, and versions have been processed, how many versions were deleted, and how much storage was released. Tells you when no job has been run for the site. Greyed out unless you have SharePoint site read access.</td><td>false</td></tr><tr><td>More Info</td><td>Opens the Extended Info flyout with the full details for the selected row.</td><td>false</td></tr></tbody></table>

## Recycle Bin

**Recycle Bin** in a site's row actions opens a **Deleted Items** list for that site, covering both the first-stage recycle bin and the second-stage (site collection) recycle bin. The most recently deleted items come first, and the list keeps loading until the whole bin is shown.

| Column          | Description                                                                                                                         |
| --------------- | ----------------------------------------------------------------------------------------------------------------------------------- |
| Leaf Name       | The name of the deleted item.                                                                                                       |
| Dir Name        | The folder or list the item was deleted from.                                                                                       |
| Item Type       | What was deleted: File, File Version, Folder, List, List Item, List Item Version, Attachment, or Web.                                |
| Item State      | **First Stage** for items in the site's recycle bin, or **Second Stage** for items that have been removed from it but can still be recovered from the site collection recycle bin. |
| Size            | The size of the item, in bytes.                                                                                                     |
| Deleted By Name | The person who deleted the item.                                                                                                    |
| Deleted Date    | When the item was deleted.                                                                                                          |

| Action             | Description                                                                                                                                                                                                         |
| ------------------ | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Restore Item       | Restores the item from the recycle bin, after you confirm. The result names the restored item and the site.                                                                                                         |
| Delete Permanently | Deletes the item from the recycle bin for good, after you confirm. It cannot be restored afterwards.                                                                                                                |

Both actions can run against several selected items, one item at a time, and each needs SharePoint site recycle bin write access. Each restore and permanent deletion is recorded in the CIPP logbook.

To empty a site's whole recycle bin in one go, use the **Recycle** tab of the storage cleanup drawer on [storage-report.md](../reports/storage-report.md "mention").

## Anonymised Reports

Microsoft 365 has a tenant-wide setting that conceals user names in usage reports, replacing them with hashes rather than user principal names. This only affects Microsoft's own usage reporting, not the SharePoint admin data this page reads, so it can only show up here in a cached report synced before CIPP moved to SharePoint admin data. Where CIPP detects that a cached report has come back anonymised, it shows a warning above the results.

The fix is on the tenant, not in CIPP: enabling the **Enable Usernames instead of pseudo anonymised names in reports** standard turns the setting off. For this page, syncing the report again or switching to live data resolves it straight away, since neither reads from the affected report.

{% include "../../../../.gitbook/includes/feature-request.md" %}
