# DLP Policy Templates

DLP policy templates are saved DLP configurations held in CIPP rather than in a tenant, so a policy you have settled on can be deployed to any number of customers without rebuilding it each time. The exception is a policy whose rules use sensitivity labels as conditions, which needs editing for each tenant (see [Sensitivity label conditions](#sensitivity-label-conditions)). Templates get here in three ways: capture one from a live policy with **Create template based on policy** on the DLP Policies page, author one from JSON in the deploy drawer, or import one from a community repository.

## Action Buttons

<details>

<summary>Deploy DLP Policy</summary>

Opens a drawer that creates a DLP policy in one or more tenants from a template or from parameters you supply yourself.

| Field | Description |
| ----- | ----------- |
| Select Tenants | The tenants to create the policy in. At least one is required, and you can pick several to deploy the same policy across a group of customers in one go. |
| Select a template (optional) | Picks a saved DLP policy template. Choosing one fills **Parameters (JSON)** with that template's stored settings, which you can then edit before deploying. |
| Parameters (JSON) | The policy settings as JSON. Required. A worked example is shown in the field until you type into it, covering the policy name, mode, workload locations and a nested `RuleParams` block for the rule created alongside the policy. `Comment` sets the policy's description in Purview; `comments` is only the note shown in CIPP's template list. |

</details>

<details>

<summary>Browse Catalog</summary>

Opens a drawer listing the DLP policy templates published in the community repositories you have configured, so you can bring one into CIPP.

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

## What a Template Carries

A template captured from an email, SharePoint or OneDrive policy carries:

* who the policy applies to: the SharePoint sites (by URL), and the sender groups for email and the users or groups whose OneDrive files are covered, including the exceptions to each (by email address, or by directory object ID for a security group that has no email address);
* every rule's conditions and exceptions, such as subject words, sender and recipient domains, sender and recipient groups, message size, file names, the sensitive information types and the sensitivity labels;
* every rule's actions and notifications, including encryption, user overrides, quarantine, redirection, incident reports, alerts and the severity.

Settings that hold Microsoft's own default are left out of a captured template, except whether the rule is turned off, whether it blocks access and for whom, and the severity: those are kept so that deploying the template puts them back. Device, Teams and Copilot settings, adaptive scopes, admin unit scopes and SharePoint's per-domain and per-user blocks are not carried. **Stop processing more rules** is not carried either: the order of rules is set in each tenant, so the same setting could stop different rules there.

Some settings name objects that belong to the tenant the template was captured from. CIPP deploys them as captured and does not look for an equivalent in the destination tenant:

* **Encryption templates.** The built-in **Encrypt** and **Do Not Forward** templates exist in every tenant. Any other encryption template comes from a sensitivity label and only exists in its own tenant.
* **Sensitivity labels** used as conditions (see [Sensitivity label conditions](#sensitivity-label-conditions)).
* **Users, groups and sites.** Email addresses, site URLs and the directory object IDs of security groups without an email address are deployed as written, so they must exist in the destination tenant. An object ID only ever exists in its own tenant. A newly created group can take a few minutes before Microsoft accepts it in a policy.

Sensitive information types in a rule's conditions are deployed by name, so a custom type deploys to any tenant that has a type with the same name. A rule built with advanced conditions keeps its types exactly as captured, so a custom type there still points at the tenant the template came from.

A template saved before sites were stored by URL names each site by its title. It still checks and deploys against a policy that already has those sites. To deploy it to a tenant that does not have the policy yet, create the template again from the policy.

## Checking and Repairing a Policy

The DLP Compliance Policy Template standard compares the policy with its template:

* The settings and locations earlier versions of CIPP checked are compared on both sides, so a notification, incident report or exception someone adds to a rule is reported as drift. A setting the template leaves out counts as Microsoft's default.
* The settings added in this version (encryption, the user override, the people a policy applies to, and the newer conditions and exceptions) are compared where the template states them.
* A rule someone added to the policy is not reported.

Deploying the template, with **Deploy DLP Policy** or by remediation, applies what the template states, adds the locations and sites the policy lacks, and puts back whether a rule is turned off, whether it blocks access and for whom, and its severity when the template leaves them out. It never removes a setting, location, site, person or rule the template does not state. When the only differences are settings the deploy would not change, remediation writes nothing, says so in the log, and the difference is reported again at the next check. Remove such a setting in Purview, or add it to the template.

CIPP checks for two cases before it writes anything, and a deploy that meets either changes nothing and reports why:

* **A rule changed to advanced conditions.** Purview cannot change a rule back from advanced conditions to the template's conditions. Delete that rule in Purview and deploy the template again.
* **A rule name used by another policy.** Rule names are unique in a tenant. Rename the rule in the template or in the other policy.

Microsoft does not let a location hold **All** together with specific sites or accounts, and a deploy never removes a location. So a template cannot move an existing policy from all sites to specific sites, or back: Microsoft refuses the change and nothing is written. Change the policy's locations in Purview, then deploy.

When Microsoft refuses part of a deploy for another reason, the result names what failed and what was written before it. The policy and any rules written before that point stay as deployed, so a new policy whose first rule is refused is left without rules: correct the template and deploy again, or delete the policy.

## Sensitivity Label Conditions

DLP rules refer to sensitivity labels by GUID, and each tenant's labels have their own GUIDs, even where the label names match. CIPP saves and deploys a template's rule conditions exactly as they were captured, so a rule that uses a sensitivity label as a condition still points at the label in the tenant the template came from. The same applies when the template is deployed through the DLP Compliance Policy Template standard.

To deploy a template like this to another tenant:

1. Open **Deploy DLP Policy**, select one destination tenant, and pick the template.
2. On [labels.md](labels.md "mention"), select that tenant and open **More Info** on each label the rule uses. The **Guid** field holds the label's GUID in that tenant.
3. In **Parameters (JSON)**, replace each source-tenant label GUID with the matching GUID from step 2, then deploy.

Repeat for each tenant, because the GUIDs differ every time. For the same reason, a template with label conditions is not suited to deploying across several tenants in one go or through a standard.

## Table Details

| Column | Description |
| -------- | -------------------------------------------------------------------------------------------------------- |
| Name     | The template name, taken from the policy it was captured from or the name in the JSON it was authored with. |
| Comments | The description saved with the template.                                                                  |
| Mode     | The enforcement mode the policy will be created in.                                                        |
| Workload | The Microsoft 365 workloads the policy will cover.                                                         |
| Enabled  | Whether the policy will be created switched on.                                                            |
| GUID     | CIPP's identifier for the template. Quote it when raising a support request about a specific template.      |

{% hint style="info" %}
A DLP policy that is pending deletion cannot be saved as a template, because the snapshot would not be deployable. Capturing one is rejected with an explanatory message rather than storing a broken template.
{% endhint %}

## Table Actions

<table><thead><tr><th>Action</th><th>Description</th><th data-type="checkbox">Bulk Action Available</th></tr></thead><tbody><tr><td>Save to GitHub</td><td>Publishes the selected template to a repository you have write access to, prompting for the repository and a commit message. Greyed out unless the GitHub integration is enabled.</td><td>true</td></tr><tr><td>Delete Template</td><td>Removes the selected template from CIPP. Policies already deployed from it are unaffected.</td><td>true</td></tr><tr><td>More Info</td><td>Opens the Extended Info flyout with the full details for the selected row.</td><td>false</td></tr></tbody></table>

{% include "../../../../.gitbook/includes/feature-request.md" %}
