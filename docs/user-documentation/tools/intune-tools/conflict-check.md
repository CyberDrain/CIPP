# Policy Conflict Check

Policy Conflict Check shows which settings in your CIPP Intune templates are already configured by a policy in the selected tenant, before you deploy the templates. Use it to find settings that an existing policy sets to a different value, which Intune reports as a conflict once both policies reach the same device. The check reads the tenant's policies as they are right now and changes nothing.

Settings catalog policies and the endpoint security policies built on the settings catalog are checked. Device configuration profiles, Administrative Templates, compliance policies and app policies are not, and neither are Linux policies.

{% hint style="info" %}
Policy Conflict Check works on a single tenant. When the tenant selector is set to All Tenants or a tenant group, the page asks you to pick a tenant instead.
{% endhint %}

## Check Templates Before Deploying

| Field              | Description                                                                                                                                          |
| ------------------ | ---------------------------------------------------------------------------------------------------------------------------------------------------- |
| Templates to check | One or more settings catalog templates stored in CIPP. Templates from a community repository can be selected once they have been imported. Required. |
| Add all templates from a package | Adds every settings catalog template tagged with the selected package to Templates to check.                                                         |
| Add all templates from a baseline | Adds every settings catalog template that any stage of the selected baseline refers to, including the templates of its packages. Lists only baselines that hold Intune templates. Shown when you have permission to view baselines. |

Adding a package or baseline fills Templates to check, where you can remove templates again or add more before running the check. Templates that cannot be checked, such as device configuration profiles and compliance policies, are left out and named in a notice.

Select **Check for conflicts** to run the check. Each selected template is compared with every policy in the tenant and with the other selected templates, so two templates that disagree with each other are reported as well.

## Filters

| Filter    | Shows                                                       |
| --------- | ----------------------------------------------------------- |
| Conflict  | Settings that the two policies set to different values.     |
| Review    | Settings that need a closer look to decide whether they clash. |
| Duplicate | Settings that both policies set to the same value.          |

## Table Details

Each row is one setting that a template and another policy both configure. Settings that only the template configures are not listed.

| Column              | Description                                                                                                 |
| ------------------- | ----------------------------------------------------------------------------------------------------------- |
| Status              | **Conflict**, **Review** or **Duplicate**. See below.                                                       |
| Setting Name        | The name of the setting.                                                                                    |
| Category            | The settings catalog category the setting belongs to.                                                       |
| Template            | The selected template that configures the setting.                                                          |
| Template Value      | The value the template sets.                                                                                |
| Other Policy        | The policy or template that configures the same setting.                                                    |
| Other Policy Type   | **Tenant policy** for a policy in the tenant, **Selected template** for another template in the same check. |
| Other Value         | The value the other policy sets.                                                                            |
| Other Assignment    | The groups the other policy is assigned to.                                                                 |
| Other Exclude       | The groups excluded from the other policy.                                                                  |
| Will Be Overwritten | Yes when the other policy is the tenant policy that deploying the template replaces.                        |

### Status

| Status    | Meaning                                                                                                                                                                                                                                                               |
| --------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Conflict  | The setting holds a single value and the two policies set it differently.                                                                                                                                                                                             |
| Review    | The setting holds a list, such as exclusions, or belongs to a repeatable item, such as a firewall rule, and the two policies differ. Intune merges some of these and reports others as a conflict. Also shown for passwords and other values that cannot be compared. |
| Duplicate | Both policies set the same value. This causes no problem today, but becomes a conflict when one of them is changed.                                                                                                                                                   |

Templates are compared as they would be deployed to the selected tenant: variables are replaced with the tenant's values and reusable settings are matched to the ones in the tenant.

{% hint style="warning" %}
Assignments are not evaluated. Two policies only clash on devices or users that receive both, so use the Other Assignment and Other Exclude columns to judge whether a reported conflict can actually happen.
{% endhint %}

### Policies with the same name

CIPP deploys a template by name: when the tenant already has a policy of the same type and platform with the name the template deploys under, deploying replaces that policy's settings instead of creating a second policy. A notice above the table names the policies that would be replaced, even when none of their settings overlap with the template. Their rows are marked **Will Be Overwritten** and describe what the deployment changes, not a conflict that remains afterwards. When several of those policies share the name, the most recently changed one is replaced. A policy with the same name but another type or platform is left alone, and deploying creates a new policy next to it.

## Table Actions

<table><thead><tr><th>Action</th><th>Description</th><th data-type="checkbox">Bulk Action Available</th></tr></thead><tbody><tr><td>More Info</td><td>Opens the Extended Info flyout with the full details for the selected row.</td><td>false</td></tr></tbody></table>

{% include "../../../../.gitbook/includes/feature-request.md" %}
