# Changes

The Licence Changes tab lists every licence added to or removed from a user in the last 30 days, with the date and who made the change. Use it to see what was assigned during a month, to check a licence invoice against what actually changed, or to find out who removed a licence from a user.

The changes are read from the tenant's Entra audit log. Each licence is its own row, so assigning three licences to a user in one go shows three rows. Only changes that succeeded are listed.

{% hint style="info" %}
The report needs Entra ID P1 or higher in the tenant, which Microsoft 365 Business Premium includes. Tenants without it may show fewer days or no changes at all, and are not collected for the cached and All Tenants views.
{% endhint %}

## Live and Cached Data

The tab opens with live data for the selected tenant. Select the **Live** chip to switch to cached data, and **Sync** to collect or refresh it for the tenant. A tenant that has never been synced shows no cached data until you do. The All Tenants view always uses cached data and only lists tenants whose cache has been collected.

## Table Details

| Column              | Description                                                                                                                                                                             |
| ------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Tenant              | The tenant the change was made in. Shown in the All Tenants view.                                                                                                                       |
| Activity Date Time  | When the licence was added or removed.                                                                                                                                                  |
| User Principal Name | The user whose licences changed.                                                                                                                                                        |
| Change              | **Added** or **Removed**.                                                                                                                                                               |
| License             | The friendly name of the licence, or its SKU name where Microsoft publishes no friendly name.                                                                                           |
| Initiated By        | Who made the change: the user's sign-in name, or the name of the application. A licence that comes from a group shows **Microsoft Azure AD Group-Based Licensing**.                     |
| Initiated By Type   | **User** when a person made the change, **Application** when an app or service did.                                                                                                     |
| Cache Timestamp     | When the row was last collected. Shown for cached data.                                                                                                                                 |

The Extended Info flyout also shows the licence's SKU name and SKU ID.

{% hint style="info" %}
Changes made by your own technicians through partner access show the technician's sign-in name from your partner tenant. Changes made through CIPP show the CIPP service account.
{% endhint %}

Changing which service plans are switched on inside a licence a user already holds is not listed, since no licence was added or removed.

## Totals

Select **Totals** above the table to switch from the list of changes to one row per licence, with how many times it was added and removed in the last 30 days and the users involved. Select **Changes** to go back. The All Tenants view shows one row per licence in each tenant.

| Column        | Description                                                                                                  |
| ------------- | ------------------------------------------------------------------------------------------------------------ |
| License       | The licence the row totals.                                                                                  |
| Added         | How many times the licence was added to a user.                                                              |
| Removed       | How many times the licence was removed from a user.                                                          |
| Net Change    | Added minus Removed, counted over the changes recorded in the last 30 days.                                  |
| Added Users   | The users the licence was added to.                                                                          |
| Removed Users | The users the licence was removed from.                                                                      |

Every change counts, including those made by group-based licensing. A user who got the same licence twice counts twice in **Added** and is named once in **Added Users**. Licences bought or cancelled are not shown, only changes to which users hold them. Totals rows have no **View User** or **Undo Change** action; switch back to **Changes** for those.

## Table Actions

<table><thead><tr><th>Action</th><th>Description</th><th data-type="checkbox">Bulk Action Available</th></tr></thead><tbody><tr><td>View User</td><td>Opens the user's page in CIPP. Greyed out where the row does not identify the user.</td><td>false</td></tr><tr><td>Undo Change</td><td>Reverses the change on the row, after you confirm. On an <strong>Added</strong> row it removes the licence; a user who also gets the licence from a group keeps it. On a <strong>Removed</strong> row it assigns the licence again, which needs a free licence in the tenant and switches on every service in the licence, whatever was switched off before. Greyed out on older changes of the same licence for the user, since only the newest one can be undone, on changes made by group-based licensing, and for anyone without permission to edit users.</td><td>false</td></tr><tr><td>More Info</td><td>Opens the Extended Info flyout with the full details for the selected row.</td><td>false</td></tr></tbody></table>

{% hint style="info" %}
An undo is a licence change of its own, so it is listed as a new row once Microsoft has logged it, which takes a few minutes. Cached data and the All Tenants view show it after the next sync. A licence that comes from a group is undone by changing the group's licences or its members.
{% endhint %}

{% include "../../../../../.gitbook/includes/feature-request.md" %}
