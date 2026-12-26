---
hidden: true
noIndex: true
---

# Defender Web Content Filtering

The web content filtering policies in Microsoft Defender for Endpoint for the selected tenant: which website categories each one blocks or audits, whoever made it. Use it to see what each client filters and to remove a policy, without opening each client's Defender portal. This is Defender's filtering on the device, not the web content filtering of Entra Global Secure Access.

With a single tenant selected the list is read live from Defender. All Tenants and tenant groups show the tenants whose policies CIPP has collected. CIPP collects them when the **Defender Web Content Filtering** baseline runs and when you select **Sync**. There is no nightly collection, so select **Sync** before relying on the All Tenants view. A tenant whose policies CIPP could not read is left out of the list.

To set the categories to block, add the **Defender Web Content Filtering** standard to a [baseline](../../tenant/baselines/template.md).

## Action Buttons

<details>

<summary>Sync</summary>

Refreshes the stored policies for the selected tenant, or for every tenant with All Tenants selected, and tracks the job's progress.

</details>

## Table Details

| Column | Description |
| ------------------ | --------------------------------------------------------------------------------------------------- |
| Tenant | The tenant the policy belongs to. Shown for All Tenants and tenant groups. |
| Policy Name | The policy's name. The baseline's own policy is named **CIPP Web Content Filtering**. |
| Blocked Categories | The website categories the policy blocks. A category CIPP does not know yet shows as Unknown (id). |
| Audited Categories | The website categories the policy records without blocking. |
| Scope | **All devices**, or the IDs of the device groups the policy covers. |
| Created By | The account that created the policy. |
| Last Update Time | When the policy was last changed. |
| Managed By Baseline | Whether the policy has the name the CIPP baseline manages. |
| Cache Timestamp | When CIPP last stored the data. Shown for stored data only. |

## Table Actions

<table><thead><tr><th>Action</th><th>Description</th><th data-type="checkbox">Bulk Action Available</th></tr></thead><tbody><tr><td>Remove</td><td>Removes the policy from the tenant it belongs to, then checks that it is gone. Its categories are no longer blocked. A policy that is already gone counts as removed. A baseline that still assigns CIPP's own policy creates it again.</td><td>true</td></tr></tbody></table>

## For a policy to take effect

A saved policy does not block anything on its own. Each device also needs:

* **Web content filtering** turned on in the Microsoft Defender portal, under **Settings** > **Endpoints** > **Advanced features**. It is on by default in Defender for Business.
* SmartScreen turned on for Microsoft Edge.
* Network protection in block mode for other browsers. The **Defender Antivirus Policy** baseline can set it.

With a third-party antivirus, only Microsoft Edge is filtered. Devices can take up to two hours to follow a change.

Defender for Business, part of Microsoft 365 Business Premium, allows one web content filtering policy per tenant, for all devices.

## Data and permissions

CIPP reads and writes these policies through the Microsoft Defender portal's own service, which Microsoft does not document. It uses the CIPP service account's access to Windows Defender ATP, so the account needs a role that can manage security settings in the tenant. Some networks cannot reach the Defender portal's servers: CIPP says so when it happens. CIPP does not read the reports of which websites people visit.

Viewing policies needs the `Security.Defender.Read` CIPP permission. Removing one needs `Security.Defender.ReadWrite`.

{% include "../../../../.gitbook/includes/feature-request.md" %}
