---
hidden: true
noIndex: true
---

# Defender Indicator Templates

A Defender indicator template is one list of files, certificates, IP addresses, URLs or domains with one action: allow, audit, warn or block. The **Defender Indicator Template** baseline keeps that list on every tenant you assign it to, shows where a tenant differs, and can take the list back again. Saving a template changes nothing in any tenant.

It works on tenants with Defender for Business (part of Microsoft 365 Business Premium), Defender for Endpoint Plan 1 or Defender for Endpoint Plan 2.

## Action Buttons

<details>

<summary>Add Template</summary>

| Field | Description |
| ------------------------- | ----------------------------------------------------------------------------------------------------- |
| Template name | The name the template is listed and picked under. Required. |
| Indicator type | File hash (SHA-256, SHA-1 or MD5), certificate thumbprint, IP address, URL or domain. It cannot be changed later. |
| Action | **Allow**, **Audit**, **Warn**, **Block** or **Block and remediate**, as far as Defender supports it for the type. |
| Values | One value per line, up to 500. The same formats as [Add Indicator](indicators.md). |
| Title | The indicator's title in Defender and in alerts. Required. |
| Note | Optional text, saved in Defender after the template mark. |
| Alert severity | Optional. |

**Allow** makes Defender trust the value on every tenant the template is deployed to, so CIPP asks you to confirm it when you create the template and on every change that keeps the action at Allow. See [Allow indicators](indicators.md#allow-indicators).

Indicators added from a template do not expire.

</details>

## Deploying a template

Add the **Defender Indicator Template** standard to a [baseline](../../tenant/baselines/template.md), pick the template, and assign the baseline to tenants. Add the standard once for each template.

The baseline compares the template with the indicators CIPP has stored for the tenant, collecting them again first if they are more than three hours old. It does not read Defender while it compares.

| What the tenant has for a value | What CIPP does |
| --------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------ |
| An indicator with the template's action for all devices that has not expired, whoever added it | Counts it as present. |
| Nothing | Adds it, when the standard fixes drift. |
| An indicator with another action, or for some device groups only, that this template did not add | Reports a conflict and names the action. It never changes that indicator, and does not add the value beside it. |
| An indicator this template added, for a value the template no longer holds | Removes it, when the standard fixes drift. |

CIPP marks what a template adds: the description in Defender starts with `CIPP template`, the first eight characters of the template's ID and the action, followed by your note. CIPP removes only indicators that carry that mark with the action they still have. If someone changes the action or the start of the description in Defender, or limits the indicator to device groups, CIPP treats it as theirs and leaves it alone.

When you change a template's action, for example from Audit to Block, CIPP adds the Block indicator first and removes the Audit indicator only once Defender has accepted the Block.

Changing only the title, note or severity is not reported as drift. CIPP uses the new text the next time it adds a value; indicators already there keep theirs.

After it adds or removes anything, the baseline collects the tenant's indicators again and checks them. What is still wrong shows as drift, and the logbook holds Defender's reason for each value it refused. When there is something open and nothing could be written, the standard shows an error that names the first ten values.

{% hint style="warning" %}
Accepting a difference on the [Alignment](../../tenant/baselines/alignment.md) page stops automatic fixing of that template for that tenant until you withdraw the acceptance, so values added to the template later are not added there.
{% endhint %}

If two templates hold the same value, the indicator belongs to the template that added it. When that template drops the value, CIPP removes the indicator, and the other template adds it back on its next run. Do not assign templates that hold the same value with different actions to one tenant: both can add their indicator before either shows a conflict, and for IP addresses, URLs and domains Defender then follows the Allow.

## Taking a template back

Deleting a template, or removing the standard from a baseline, leaves its indicators in the tenants. To remove them:

1. Edit the template and empty **Values**.
2. Let the baseline run once with fixing turned on, and check on [Alignment](../../tenant/baselines/alignment.md) that every tenant is compliant.
3. Delete the template.

## Table Details

| Column | Description |
| ------------------------- | ------------------------------------------------------------------------- |
| Template Name | The name the template was saved under. |
| Indicator Type | FileSha256, FileSha1, FileMd5, CertificateThumbprint, IpAddress, Url or DomainName. |
| Action | Allowed, Audit, Warn, Block or BlockAndRemediate. |
| Value Count | How many values the template holds. |
| Title | The title given to the indicators. |
| Description | The note added after the template mark. |
| Severity | The alert severity, if one was chosen. |

Selecting a row shows every field, including the values.

## Table Actions

<table><thead><tr><th>Action</th><th>Description</th><th data-type="checkbox">Bulk Action Available</th></tr></thead><tbody><tr><td>Edit Template</td><td>Opens the template so that its action, values, title, note and severity can be changed. Tenants get the change on the next baseline run.</td><td>false</td></tr><tr><td>Delete Template</td><td>Deletes the template. Indicators it already added stay in the tenants.</td><td>true</td></tr></tbody></table>

## Prerequisites

Indicators only take effect on devices that meet Microsoft's requirements. IP address, URL and domain indicators need network protection in block mode, and file indicators need file hash computation turned on. See the [prerequisites for indicators](indicators.md#prerequisites).

## Data and permissions

Viewing templates needs the `Security.Defender.Read` CIPP permission. Adding, editing and deleting them needs `Security.Defender.ReadWrite`, and a role limited to some tenants cannot edit or delete a template. The baseline adds and removes indicators with the application permission `Ti.ReadWrite.All`.

{% include "../../../../.gitbook/includes/feature-request.md" %}
