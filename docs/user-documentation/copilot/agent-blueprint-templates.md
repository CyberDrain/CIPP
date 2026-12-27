---
hidden: true
noIndex: true
---

# Agent Blueprint Templates

The **Blueprint Templates** tab holds agent identity blueprints to deploy to your tenants. To deploy one, add the **Agent Blueprint Template** standard to a baseline and pick the template.

The baseline finds the blueprint by name and creates it when it is missing. It reports drift when the description differs, a sponsor or permission is missing, or agents inherit anything other than the template's permissions. Sponsors and permissions added in the tenant are kept, and a disabled blueprint stays disabled.

{% hint style="warning" %}
The template's permissions are granted with admin consent in every tenant the baseline is assigned to. Removing one from the template does not remove it from tenants.
{% endhint %}

{% hint style="info" %}
Agents cannot sign in until the blueprint has a secret or certificate. Add one per tenant with **Manage Secrets and Certificates** on the Blueprints tab.
{% endhint %}

Viewing templates needs `Tenant.ApplicationTemplates.Read`; changing them needs `Tenant.ApplicationTemplates.ReadWrite`.

## Template settings

| Setting                | Description                                                                                                                                                                                  |
| ---------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Blueprint name         | The blueprint's name in every tenant. It cannot be changed later, and two templates cannot share it.                                                                                         |
| Description            | Optional. Leave it empty to leave descriptions alone.                                                                                                                                        |
| Sponsors               | Users or groups accountable for the blueprint, as they exist in every tenant, for example `admin@%defaultdomain%`. A tenant where a sponsor is not found reports no data and is not changed. |
| Permissions agents get | The application and delegated permissions agents inherit. They are granted to the blueprint, and agents inherit nothing else.                                                                |

## Table Actions

<table><thead><tr><th>Action</th><th>Description</th><th data-type="checkbox">Bulk Action Available</th></tr></thead><tbody><tr><td>Edit Template</td><td>Opens the template for editing. Blueprints already deployed are updated the next time a baseline with remediation runs.</td><td>false</td></tr><tr><td>Delete Template</td><td>Removes the template from CIPP. Blueprints already deployed from it are not changed.</td><td>true</td></tr><tr><td>More Info</td><td>Opens the Extended Info flyout with the full details for the selected row.</td><td>false</td></tr></tbody></table>

{% include "../../../.gitbook/includes/feature-request.md" %}
