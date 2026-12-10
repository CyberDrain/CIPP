---
hidden: true
noIndex: true
---

# Remote Domain Templates

This page is the **Templates** tab of the Remote Domains page. It lists the remote domain templates saved in CIPP. Templates are stored in CIPP rather than in a tenant. Add a template with the **New Template** button, or capture an existing remote domain with the **Create template based on remote domain** action on the [list-remote-domains.md](list-remote-domains.md "mention") page.

A template is matched to a tenant's remote domains by its **domain name**. Deploying it updates the remote domain that already covers that domain, which keeps its name, or creates one when the tenant has none. Only the settings the template holds are written. A template with the domain name `*` therefore changes the tenant's Default remote domain.

To keep a remote domain in place over time, add the **Remote Domain Template** standard to a baseline and pick the template there. The baseline reports drift when a setting differs from the template and can put it back.

## Action Buttons

<details>

<summary>New Template</summary>

Opens the remote domain form and saves the result as a template instead of changing a tenant. The form offers the same settings as **New Remote Domain** on the [list-remote-domains.md](list-remote-domains.md "mention") page. Click **Create Template** to save it.

</details>

## Table Details

| Column               | Description                                                                                   |
| -------------------- | --------------------------------------------------------------------------------------------- |
| Name                 | The template name, which is also the name given to a remote domain it creates.                |
| Domain Name          | The external domain the template applies to. `*` is the Default remote domain.                |
| Allowed OOF Type     | Which out of office replies are sent to the domain.                                           |
| Auto Reply Enabled   | Whether automatic replies from inbox rules are sent to the domain.                            |
| Auto Forward Enabled | Whether mail can be forwarded to the domain automatically.                                    |
| TNEF Enabled         | Whether rich text format is always used, never used, or left to the sender's Outlook settings. |

The Extended Info flyout shows every setting the template holds, and its GUID.

## Table Actions

<table><thead><tr><th>Action</th><th>Description</th><th data-type="checkbox">Bulk Action Available</th></tr></thead><tbody><tr><td>Deploy Template</td><td>Opens the form filled in with the template's settings and a tenant picker. Select the target tenants, adjust the settings if this deployment should differ from the template, and click <strong>Deploy</strong>. The result for each tenant is shown in the drawer.</td><td>false</td></tr><tr><td>Edit Template</td><td>Opens the form filled in with the selected template's settings. Change what you need and click <strong>Update Template</strong>; the template keeps its GUID. Remote domains already deployed from the template are not changed.</td><td>false</td></tr><tr><td>Delete Template</td><td>Removes the selected template from CIPP. Remote domains already deployed from the template are not changed.</td><td>true</td></tr><tr><td>More Info</td><td>Opens the Extended Info flyout with the full details for the selected row.</td><td>false</td></tr></tbody></table>

{% include "../../../../.gitbook/includes/feature-request.md" %}
