# Retention Policy Templates

Retention policy templates are saved retention configurations held in CIPP rather than in a tenant, so a policy you have settled on can be deployed to any number of customers without rebuilding it each time. Templates get here in two ways: capture one from a live policy with **Create template based on policy** on the Purview Retention Policies page, or import one from a community repository. The deploy drawer deploys JSON you enter without saving it as a template.

A template creates a policy of the kind Microsoft uses for Exchange, SharePoint, OneDrive and Microsoft 365 Groups. The retention policy template standard counts a template as deployed only when a policy of that kind has its name: a Teams, Viva Engage or Copilot retention policy with the same name does not count, and deploying the template to that tenant fails because Microsoft keeps policy names unique.

## Action Buttons

<details>

<summary>Deploy Retention Policy</summary>

Opens a drawer that creates a retention policy in one or more tenants from a template or from parameters you supply yourself.

| Field | Description |
| ----- | ----------- |
| Select Tenants | The tenants to create the policy in. At least one is required, and you can pick several to deploy the same policy across a group of customers in one go. |
| Select a template (optional) | Picks a saved retention policy template. Choosing one fills **Parameters (JSON)** with that template's stored settings, which you can then edit before deploying. |
| Parameters (JSON) | The policy settings as JSON. Required. A worked example is shown in the field until you type into it, covering the policy name, workload locations and a nested `RuleParams` block holding the retention duration and action. |
| Apply Preservation Lock (permanent) | Off by default. Turn it on only to lock the policy in every selected tenant. It shows a warning and a second switch, **I understand this cannot be undone**, which must be on before **Deploy** is available. Changing the selected tenants, template or policy JSON clears the confirmation. Include the retention rule settings in **Parameters (JSON)**. For a new retention policy without a label, CIPP creates the policy and its rule, then requests the lock. To deploy a new policy that applies or publishes a retention label, leave the switch off. Microsoft applies the lock only once the policy has finished distributing, so the first deploy usually reports that the lock is not applied yet: deploy again with the switch on when the policy has distributed. For an existing policy, CIPP checks the enabled setting and retention rule settings specified in the template. If any differ, CIPP lists the differences and leaves the policy alone. If they match, CIPP sends only the lock: the policy keeps its current settings and locations. A policy that is already locked is left as it is. If CIPP cannot confirm the lock, check the policy in Purview before retrying. After a deploy that did not apply the lock, the confirmation is cleared. A template's own **Restrictive Retention** value never turns this on. |

</details>

<details>

<summary>Browse Catalog</summary>

Opens a drawer listing the retention policy templates published in the community repositories you have configured, so you can bring one into CIPP.

| Field | Description |
| ----- | ----------- |
| Search Templates | Narrows the list by template name, category or repository. |
| Repository | Restricts the list to chosen repositories. Shown once you have more than one repository configured. |
| Category | Restricts the list to chosen categories. Shown once the available templates span more than one category. |
| Card and list view | Switches between template cards and a compact list. |
| All, Not Imported, Imported, Updates | Filters by import state. **Updates** narrows to templates you already imported that have since changed upstream. |
| Select all | Selects every template currently listed, for importing in one go. |
| Force re-import | Imports a template again even when CIPP already holds it, overwriting the copy you have. |
| Import Selected | Imports everything you have ticked. |

Each template also carries its own **Preview** and **Import** buttons, and is chipped **Imported** or **Update Available** so you can see its state at a glance.

{% hint style="info" %}
Be sure to check out [community-repos](../../tools/community-repos/ "mention") for more on setting up repositories.
{% endhint %}

</details>

## Table Details

| Column | Description |
| --------------------- | ---------------------------------------------------------------------------------------------------------- |
| Name                  | The template name, taken from the policy it was captured from or the name in the JSON it was authored with. |
| Comments              | The description saved with the template.                                                                    |
| Enabled               | Whether the policy will be created switched on.                                                             |
| Restrictive Retention | Whether the policy the template was captured from had Preservation Lock set. Deploying the template does not apply it. |
| GUID                  | CIPP's identifier for the template. Quote it when raising a support request about a specific template.       |

{% hint style="danger" %}
Preservation Lock cannot be undone. Once it is set, nobody, including a Global Administrator, can disable or delete that policy, remove locations from it, or shorten its retention period.

A template's **Restrictive Retention** value never applies the lock: deploying a template from the drawer, a baseline or a standard leaves it off, and the result says so when the template has it set. To apply it, deploy from **Deploy Retention Policy** with **Apply Preservation Lock (permanent)** turned on and **I understand this cannot be undone** confirmed. Microsoft does not offer this setting in the Purview portal at all, specifically to guard against it being applied by accident. See [Preservation Lock](https://learn.microsoft.com/purview/retention-preservation-lock) for Microsoft's guidance.
{% endhint %}

## Table Actions

<table><thead><tr><th>Action</th><th>Description</th><th data-type="checkbox">Bulk Action Available</th></tr></thead><tbody><tr><td>Save to GitHub</td><td>Publishes the selected template to a repository you have write access to, prompting for the repository and a commit message. Greyed out unless the GitHub integration is enabled.</td><td>true</td></tr><tr><td>Delete Template</td><td>Removes the selected template from CIPP. Policies already deployed from it are unaffected.</td><td>true</td></tr><tr><td>More Info</td><td>Opens the Extended Info flyout with the full details for the selected row.</td><td>false</td></tr></tbody></table>

{% include "../../../../.gitbook/includes/feature-request.md" %}
