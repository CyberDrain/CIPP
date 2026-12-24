# Log Searches

This page lists the searches you started under Manual Searches: whether Microsoft has finished each one, whether CIPP has downloaded its records, and whether they were checked against your alerts. CIPP looks for finished searches every 15 minutes. Alerts themselves are raised from the live feed shown on the Log Collection tab.

## Search Options

The Search Options panel controls how far back the list is shown, filtered on each search's start time. It defaults to the last 48 hours.

| Field            | Description                                                                                                |
| ---------------- | ---------------------------------------------------------------------------------------------------------- |
| Date Filter Type | Choose `Relative` to look back a set amount of time from now, or `Start / End` to specify an exact window. |
| Last             | Shown for a relative filter. The number of hours or days to look back.                                     |
| Interval         | Shown for a relative filter. Whether the number above counts Hours or Days.                                |
| Start Date       | Shown for a start and end filter. The beginning of the range.                                              |
| End Date         | Shown for a start and end filter. The end of the range.                                                    |

Select **Apply Filters** to reload the list for the chosen range.

## Search Health

Beneath the Search Options panel, a row of chips summarises the windows currently in view:

* **All log searches healthy** - No search in the range has failed permanently. Replaced by a count of searches that failed permanently when any have.
* **Currently searching** - How many searches are still in progress, meaning Microsoft has not finished them or CIPP has not downloaded them yet.
* **Skipped (auditing off)** - How many searches were skipped because unified auditing is not enabled for the tenant. Only shown when there are any.

{% hint style="warning" %}
A skipped search returned no audit data, because unified auditing is off for the tenant. Enable unified auditing on that tenant, then start the search again.
{% endhint %}

## Table Details

| Column        | Description                                                                                                                                                                                 |
| ------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Tenant        | The tenant the search belongs to, shown as its default domain name.                                                                                                                  |
| Type          | `Manual` for a search you started. |
| Window Start  | Start of the searched period, in UTC.                                                                                                                                                         |
| Window End    | End of the searched period, in UTC.                                                                                                                                                           |
| State         | Where the search is: `Created`, `Downloaded`, `Retry`, `DeadLetter` (failed permanently) or `Skipped` (unified auditing off for the tenant). |
| Search Status | The underlying Graph audit log search status, such as `notStarted`, `running` or `succeeded`, refreshed on each poll.                                                                       |
| Record Count  | Number of audit records the search returned and downloaded.                                                                                                                  |
| Matched Count | Number of downloaded records that matched an alert rule during processing.                                                                                                                  |
| Last Error    | The most recent error recorded for the search. Blank when healthy.                                                                                                                          |

{% hint style="info" %}
This list honours the tenant selector at the top of CIPP. Choose All Tenants to see the searches of every tenant.
{% endhint %}

To start a search of your own, use the Manual Searches tab.

{% include "../../../../../.gitbook/includes/feature-request.md" %}
