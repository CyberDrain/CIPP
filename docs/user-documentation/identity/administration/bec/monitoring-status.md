---
hidden: true
noIndex: true
description: Check that Account Monitoring is collecting logs from each monitored tenant, and pause or resume a tenant.
---

# Monitoring Status

The **Monitoring Status** tab of [Flagged Accounts](flagged-accounts.md) shows whether CIPP is collecting logs from each monitored tenant. It follows the tenant selector, and lists every tenant when All Tenants is selected. Only tenants that are included in the settings are listed, after CIPP has tried to collect from them for the first time.

Each tenant has two rows: **Sign-ins and directory changes** and **Exchange changes**.

| Column         | Meaning                                                                          |
| -------------- | -------------------------------------------------------------------------------- |
| Tenant         | The monitored tenant.                                                            |
| Logs           | Which logs the row is about.                                                     |
| Status         | See the table below.                                                             |
| Last Collected | When CIPP last collected the logs successfully.                                  |
| Last Activity  | When the logs last held something new. Empty when nothing has been received yet. |
| Error          | The last error, when collecting failed.                                          |

| Status                 | Meaning                                                                                                                                             |
| ---------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------- |
| Healthy                | CIPP collected the logs in the last 15 minutes.                                                                                                     |
| Behind                 | CIPP has not collected the logs for more than 15 minutes. Accounts in this tenant are flagged late until it catches up.                             |
| Failed                 | The last attempt ended in an error, shown in the **Error** column. CIPP tries again every minute.                                                  |
| Disabled due to errors | Collecting failed 10 times in a row, which takes about 10 minutes, so CIPP stopped trying. The tenant is not monitored until you fix the cause and resume it. |
| Paused                 | Someone paused monitoring for the tenant.                                                                                                           |
| Starting               | CIPP is starting to collect the logs.                                                                                                               |

A row that is **Healthy** with an old or empty **Last Activity** is being collected but holds nothing new. Check that unified audit logging is turned on in the tenant.

## Actions

| Action            | What it does                                                                                                                                                                                  |
| ----------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Pause monitoring  | Stops collecting logs for the tenant until it is resumed. The tenant stays included in the settings, and its flagged accounts are kept.                                                        |
| Resume monitoring | Starts collecting again for a tenant that is paused, failed or disabled due to errors, and clears the stored error. Collection continues from where it stopped, up to 7 days back.            |

Both actions apply to the whole tenant, whichever row they are started from.

Switch on **Alert when logs ingestion is failing or behind more than 1 hour** on the [Monitoring Settings](monitoring-settings.md) tab to be told when a tenant is **Failed**, **Disabled due to errors** or more than an hour behind.

{% include "../../../../../.gitbook/includes/feature-request.md" %}
