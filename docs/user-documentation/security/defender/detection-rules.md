---
hidden: true
noIndex: true
---

# Custom Detections

The custom detection rules in Microsoft Defender XDR for the selected tenant: advanced hunting queries that Defender runs on a schedule, raising an alert when they match. Use it to see the rules each client has, switch them on or off and remove them, without opening each client's Defender portal. Rules are written and edited in the Microsoft Defender portal, or kept the same across clients with [custom detection templates](detection-rule-templates.md).

With a single tenant selected the list is read live from Microsoft. All Tenants and tenant groups show the data stored by CIPP, which is refreshed every night. Microsoft can take a moment to show a change. After switching or removing rules, select **Sync** to see the change in All Tenants.

## Action Buttons

<details>

<summary>Sync</summary>

Refreshes the stored custom detections for the selected tenant, or for every tenant with All Tenants selected, and tracks the job's progress.

</details>

## Table Details

| Column | Description |
| --- | --- |
| Tenant | The tenant the rule belongs to. Shown for All Tenants and tenant groups. |
| Display Name | The rule's name. |
| What It Does | The rule's description. When the rule has none, the description of the alert it raises. |
| Severity | The severity of the alert the rule raises: informational, low, medium or high. |
| State | On, Off, or Switched off by Microsoft. |
| Runs | Near real time, Every hour, Every 3 hours, Every 12 hours or Every 24 hours. Any other interval is shown as Microsoft returns it. |
| Automatic Actions | Whether the rule also acts on what it finds, for example by isolating a device, disabling an account or deleting an email. |
| Created By | The account or application that created the rule. |
| Created Date Time | When the rule was created. |
| Cache Timestamp | When CIPP last stored the data. Shown for stored data only. |

Selecting a row also shows who last changed the rule and when, its ID and its query.

## Table Actions

<table><thead><tr><th>Action</th><th>Description</th><th data-type="checkbox">Bulk Action Available</th></tr></thead><tbody><tr><td>Save as template</td><td>Saves the rule as a <a href="detection-rule-templates.md">custom detection template</a>. Automatic actions and device scope are left out, and the result says which. The rule in the tenant stays as it is, so assigning the template back to that tenant reports a conflict until the rule is removed.</td><td>true</td></tr><tr><td>Switch on</td><td>Switches the rule on. It runs straight away, with any automatic actions it has. Microsoft checks the query at this point and refuses a broken one, and the result shows its reason. A rule that Microsoft switched off may be switched off again until its query is fixed in the Defender portal.</td><td>true</td></tr><tr><td>Switch off</td><td>Switches the rule off. It raises no alerts until it is switched on again.</td><td>true</td></tr><tr><td>Remove</td><td>Removes the rule from the tenant it belongs to. Microsoft keeps the alerts the rule already raised. Removing cannot be undone. A rule that is already gone counts as removed.</td><td>true</td></tr></tbody></table>

With several rows selected, CIPP works through them tenant by tenant and reports each rule. Microsoft allows about 100 rule changes a minute, so with a very large selection some rules may fail. Select those again after a minute.

## What to expect

* Alerts from these rules show on the Incidents and Alerts pages.
* A rule only fires when the tenant collects the data it looks at. A query on data that the tenant's licences or connectors do not provide never matches.
* A rule that fails on every run still shows as On until Microsoft switches it off.

## Data and permissions

CIPP reads and changes custom detections with the application permission `CustomDetection.ReadWrite.All` on Microsoft Graph. It is added to the CIPP application when the tenant's permissions are updated, so a tenant may need its permissions refreshed before the first read or change succeeds. A new permission can take up to an hour to work. Microsoft offers this API in the global cloud only.

CIPP reads the rules only. It does not run their queries, and it does not read or store results, alerts or evidence. From this page the only thing it changes on a rule is whether it is on or off. Rules kept by a template are also created and updated by the baseline.

The nightly refresh covers tenants licensed for Microsoft Defender XDR, Defender for Endpoint Plan 2, Defender for Office 365 Plan 2, Defender for Identity or Defender for Cloud Apps.

Viewing custom detections needs the `Security.Defender.Read` CIPP permission. Saving, switching and removing them needs `Security.Defender.ReadWrite`.

{% include "../../../../.gitbook/includes/feature-request.md" %}
