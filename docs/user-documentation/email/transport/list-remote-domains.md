# Remote Domains

This page lists the remote domains configured in the selected tenant's Exchange Online organisation. A remote domain controls what Exchange sends to one external domain: out of office replies, automatic replies and forwards, delivery reports, and the message format. Every tenant has a **Default** remote domain (domain name `*`) that applies to every external domain without an entry of its own. From here you can create, edit and delete remote domains, and capture one as a template to deploy to other tenants. Viewing the list requires the `Exchange.RemoteDomain.Read` permission, and every action on the page requires `Exchange.RemoteDomain.ReadWrite`.

With **All Tenants** or a tenant group selected, existing remote domains can still be edited and deleted, but **New Remote Domain** is greyed out: select a single tenant to create one. Saved remote domain templates are on the **Templates** tab of this page, described on [list-remote-domain-templates.md](list-remote-domain-templates.md "mention").

## Action Buttons

<details>

<summary>New Remote Domain</summary>

Opens a form that creates a remote domain in the selected tenant. Fill in the settings and click **Create Remote Domain**. If the tenant already has a remote domain for the domain name you enter, that remote domain is updated instead of a second one being created, and it keeps its name.

* **Name**: the display name of the remote domain. The name of the Default remote domain cannot be changed.
* **Domain name**: the external domain the settings apply to, for example `contoso.com`, or `*.contoso.com` to include subdomains. It cannot be changed on an existing remote domain.
* **Out of office replies sent to this domain**: external replies only, external replies plus those from older Outlook versions, internal replies (the domain is treated as part of the organisation), or none.
* **Allow automatic replies**: replies sent by inbox rules, as opposed to out of office messages.
* **Allow automatic forwarding**: whether users and inbox rules can forward mail to this domain automatically. The tenant's outbound spam policy and transport rules can block automatic forwarding as well, and a block in any of them wins.
* **Allow delivery reports**, **Allow non-delivery reports** and **Allow meeting forward notifications**.
* **Use rich text format (TNEF, winmail.dat)**: **Always**, **Never**, or follow each sender's Outlook settings. Choose **Never** when recipients in the domain receive `winmail.dat` attachments.
* **MIME character set** and **Non-MIME character set**: used when a message does not specify one. Leave them blank to keep the Exchange default.

</details>

## Filters

| Filter                       | Shows                                                              |
| ---------------------------- | ------------------------------------------------------------------ |
| Automatic forwarding allowed | Remote domains that mail can be forwarded to automatically.        |
| Automatic replies allowed    | Remote domains that receive automatic replies from inbox rules.    |

## Table Details

| Column                  | Description                                                                                                       |
| ----------------------- | ----------------------------------------------------------------------------------------------------------------- |
| Name                    | The remote domain's name in Exchange Online.                                                                      |
| Domain Name             | The external domain the settings apply to. `*` is the Default remote domain.                                      |
| Allowed OOF Type        | Which out of office replies are sent to the domain: `External`, `ExternalLegacy`, `InternalLegacy` or `None`.     |
| Auto Reply Enabled      | Whether automatic replies from inbox rules are sent to the domain.                                                |
| Auto Forward Enabled    | Whether mail can be forwarded to the domain automatically.                                                        |
| Delivery Report Enabled | Whether delivery reports are sent to the domain.                                                                  |
| NDR Enabled             | Whether non-delivery reports are sent to the domain.                                                              |
| TNEF Enabled            | Whether rich text format is always used (`Yes`), never used (`No`), or left to the sender's Outlook settings (empty). |

The Extended Info flyout also shows the meeting forward notification setting, the character sets, and when the remote domain was last changed. The full set of properties is described in the Microsoft documentation for [Get-RemoteDomain](https://learn.microsoft.com/en-us/powershell/module/exchange/get-remotedomain?view=exchange-ps).

## Table Actions

<table><thead><tr><th>Action</th><th>Description</th><th data-type="checkbox">Bulk Action Available</th></tr></thead><tbody><tr><td>Edit Remote Domain</td><td>Opens the form filled in with the selected remote domain's settings. Change what you need and click <strong>Update Remote Domain</strong>; only the settings you change are written. The form is described under <strong>New Remote Domain</strong> above.</td><td>false</td></tr><tr><td>Create template based on remote domain</td><td>Saves the selected remote domain as a template on the <a data-mention href="list-remote-domain-templates.md">list-remote-domain-templates.md</a> page, so its settings can be deployed to other tenants.</td><td>false</td></tr><tr><td>Delete Remote Domain</td><td>Permanently removes the selected remote domain from the tenant. The external domain then follows the Default remote domain. Greyed out for the Default remote domain, which cannot be deleted.</td><td>true</td></tr><tr><td>More Info</td><td>Opens the Extended Info flyout with the full details for the selected row.</td><td>false</td></tr></tbody></table>

{% include "../../../../.gitbook/includes/feature-request.md" %}
