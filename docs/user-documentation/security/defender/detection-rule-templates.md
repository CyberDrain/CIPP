---
hidden: true
noIndex: true
---

# Custom Detection Templates

A custom detection template is one Microsoft Defender XDR custom detection rule: its advanced hunting query, how often it runs, the alert it raises and the entities the alert names. The **Defender Custom Detection Template** baseline keeps that rule on every tenant you assign it to and shows where a tenant differs. Saving a template changes nothing in any tenant.

It works on tenants licensed for Microsoft Defender XDR, Defender for Endpoint Plan 2, Defender for Office 365 Plan 2, Defender for Identity or Defender for Cloud Apps. A template only raises alerts: it takes no automatic action and covers all devices.

## Action Buttons

<details>

<summary>Add Template</summary>

| Field | Description |
| ------------------------------- | ---------------------------------------------------------------------------------------------------- |
| Start from | **Blank**, or one of three rules adapted from Microsoft's Azure-Sentinel repository (MIT licence). The form shows where each comes from and which data it needs. |
| Rule name | The name of the rule in Defender, and of the template. No two templates may share it. |
| Severity | Informational, low, medium or high. |
| Runs | Near real time, every hour, every 3 hours, every 12 hours or every 24 hours. |
| Query (KQL) | The advanced hunting query, sent exactly as written. CIPP variables are not filled in. It must return `Timestamp` and `ReportId` from the same event, and every column you map. A query that picks its columns, for example with `project` or `summarize`, must name them. |
| Alert title | The title of the alerts. No two templates may share it. May name query columns as `{{column}}`, at most three in the title and description together. |
| Alert description | The text of the alerts. |
| Recommended actions | Optional advice shown on the alert. |
| MITRE ATT&CK | At least one tactic. Technique IDs, such as T1098 or T1098.005, are optional. |
| Entity mapping | At least one entity, such as an account or a device, with the query column that holds it. |
| Alert details | Optional query columns shown on the alert, each under its own name. |

A near real time query cannot hold comments.

</details>

You can also save a rule you already have: on [Custom Detections](detection-rules.md), use **Save as template**. Automatic actions and device scope are left out, and the result names them. The rule stays in the tenant you saved it from, so assigning the template to that tenant reports a conflict until you remove the original.

## Deploying a template

Add the **Defender Custom Detection Template** standard to a [baseline](../../tenant/baselines/template.md), pick the template, and assign the baseline to tenants. Add the standard once for each template.

The baseline compares the template with the custom detections CIPP has stored for the tenant, collecting them again first if they are more than three hours old. It does not read Defender while it compares. CIPP keeps the rule whose ID is `cipp-` followed by the template's ID; no other rule is ever changed.

| What the tenant has | What CIPP does |
| --------------------------------------------------- | -------------------------------------------------------------------------------- |
| The rule, matching the template and switched on | Reports it in line. |
| No rule with the template's ID | Creates it switched on, when the standard fixes drift. After a deleted rule is created again, Microsoft can leave it out of its list for an hour or more. Until it is listed, it does not show on Custom Detections and a new compare can report it as missing. |
| The rule, different or switched off by a person | Updates it in place and switches it on, when the standard fixes drift. It is never deleted and created again. |
| The rule, matching the template but switched off by Microsoft | Reports it and leaves it off. Once you change the template, CIPP updates the rule and switches it on. |
| Another rule with the same name or alert title | Reports a conflict with that rule's name, and writes nothing for this template. |

The query is compared exactly, including upper and lower case, because query language is case sensitive. Line endings, spaces at the end of lines and blank lines before and after the query do not count. Automatic actions or a device scope added to the rule in Defender count as differences, and CIPP removes them. Alert details are compared only when the template has some, because Microsoft cannot remove them with an update.

When Microsoft refuses a rule, the standard shows why. A query on a table the tenant does not have, for example, means the licence or the connector that fills the table is missing.

{% hint style="warning" %}
A new rule runs at once over the last 30 days, so expect older events in its first alerts, at most 150 a run. A rule on data the tenant does not collect never fires. CIPP cannot tell whether a rule fails when it runs. Alerts show on the Incidents and Alerts pages.
{% endhint %}

Removing the standard from a baseline, or deleting the template, leaves the rule in the tenants. Remove it on [Custom Detections](detection-rules.md).

## Table Details

| Column | Description |
| ------------- | ---------------------------------------------- |
| Display Name | The rule's name. |
| Alert Title | The title of the alerts it raises. |
| Severity | The severity of the alerts. |
| Runs | How often the rule runs. |
| Tactic Names | Its MITRE ATT&CK tactics. |

Selecting a row also shows the alert description, the recommended actions, the template's ID and the query.

## Table Actions

<table><thead><tr><th>Action</th><th>Description</th><th data-type="checkbox">Bulk Action Available</th></tr></thead><tbody><tr><td>Edit Template</td><td>Opens the template to change it. Tenants get the change on the next baseline run.</td><td>false</td></tr><tr><td>Delete Template</td><td>Deletes the template. Rules it already created stay in the tenants.</td><td>true</td></tr></tbody></table>

## Data and permissions

Viewing templates needs the `Security.Defender.Read` CIPP permission. Adding, editing and deleting them needs `Security.Defender.ReadWrite`, and a role limited to some tenants cannot edit or delete a template. The baseline reads and writes rules with the application permission `CustomDetection.ReadWrite.All`.

{% include "../../../../.gitbook/includes/feature-request.md" %}
