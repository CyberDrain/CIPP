# CIPPDB Cache

CIPPDB Cache lets SuperAdmins browse the cached data CIPP collects from each tenant for its reports, delete individual records, empty an entire cache type for a tenant, queue a fresh sync of one cache type from Microsoft, or start a refresh of every cache type for every tenant. Prefer this page over Table Maintenance when you need to inspect or clear cached report data.

{% hint style="danger" %}
This is advanced SuperAdmin functionality. Deletes take effect immediately and cannot be undone. Emptied or removed rows only return after the next nightly cache refresh, a manual **Sync Cache** or **Refresh All Caches** from this page, or **Refresh CIPPDB Cache** on the [tenants.md](../settings/tenants.md "mention") settings tab.
{% endhint %}

## Refresh All Caches

The **Refresh All Caches** button at the top of the page re-collects every cache type for every tenant straight away, the same refresh that runs every night. After you confirm, it runs in the background at low priority so other work in CIPP goes first, and a large estate can take several hours. While it runs, the button reads **Refreshing All Caches** and is greyed out, and a progress tracker beside it shows how far it has got. The grid reloads when it finishes.

If a full refresh is already running, nothing new is started and the result says the request was skipped.

## Selecting a Cache Type

The panel on the left lists every cache type from the CIPPDB catalogue. Selecting a type loads its rows for the tenant currently chosen in the CIPP header.

| Control         | Description                                                                                                                   |
| --------------- | ----------------------------------------------------------------------------------------------------------------------------- |
| Search box      | Filters the type list as you type. Matches friendly name, type key, and description (case-insensitive).                       |
| Category filter | Restricts the type list to one category (Identity, Exchange, Intune, and so on), or **All**.                                  |

## Tenant Scope

This page uses the global tenant picker in the CIPP header. There is no separate tenant selector on the page. Changing the header tenant clears the grid and reloads the selected type for the new tenant when one is already selected.

**AllTenants** is allowed and reads that type for every tenant. Prefer a single tenant for large collections.

## Cache Contents

Each row is one cached record, and the columns are taken from the data itself. When the tenant is **AllTenants**, a **Tenant** column shows which tenant each row belongs to.

| Button      | Description                                                                                                                                                                                                 |
| ----------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Sync Cache  | Queues a re-collection of the selected type from Microsoft for the current tenant (or every tenant when AllTenants is selected). Runs in the background, and the grid refreshes when it finishes. The OneDrive and SharePoint site listings are collected alongside other cache types and cannot be synced on their own, so the button is greyed out for them. |
| Empty Cache | Deletes every data row of the selected type for the selected tenant and resets that type's record count to zero, after confirmation. When the tenant is AllTenants, that type is cleared for every tenant. |
| Refresh     | Reloads the current type for the current header tenant (table toolbar).                                                                                                                                     |

{% hint style="warning" %}
Emptying a cache for AllTenants is a cross-tenant wipe of that collection. Confirm carefully.
{% endhint %}

{% hint style="info" %}
A **Mailboxes** sync from this page collects mailbox rows only. Mailbox permissions, calendar permissions, and rules are separate cache types and must be synced on their own.
{% endhint %}

## Table Actions

<table><thead><tr><th>Action</th><th>Description</th><th data-type="checkbox">Bulk Action Available</th></tr></thead><tbody><tr><td>Delete</td><td>Removes the selected cache records and lowers the type's record count to match, after confirmation.</td><td>true</td></tr></tbody></table>

{% hint style="info" %}
Large collections (Users, Devices, Mailboxes, SharePoint permissions, and similar) can take time to load. Prefer a single tenant unless you need an estate-wide view.
{% endhint %}

{% include "../../../../.gitbook/includes/feature-request.md" %}
