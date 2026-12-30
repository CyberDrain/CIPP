# Purview Retention Policies

Microsoft Purview retention policies control how long content is kept and what happens when that period ends. A policy sets the scope of workloads it applies to, and the retention rules attached to it carry the duration and the end of period action. This page lists the retention policies in the selected tenant, shows how many rules each one carries, and lets you enable, disable, delete or capture them as reusable templates. Teams, Viva Engage and Microsoft Copilot retention policies (which Microsoft keeps apart from the others as app retention policies) are listed too.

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

## Table Details

| Column | Description |
| ---------------------- | ------------------------------------------------------------------------------------------------------- |
| Name                   | The policy name.                                                                                        |
| Enabled                | Whether the policy is currently switched on.                                                            |
| Scoped Locations       | The Microsoft 365 locations the policy actually covers: Exchange, SharePoint, OneDrive, Microsoft 365 Groups, Teams Chats, Teams Channels, Skype, Public Folders or Adaptive Scope. For a Teams, Viva Engage or Copilot policy it shows what the policy retains instead: Teams Chats, Teams Channel Messages, Teams Private Channel Messages, Teams Call Logs and Call Data Records, Viva Engage, Microsoft Copilot Experiences, Microsoft Copilot Memory, Enterprise AI Apps or Other AI Apps, named as in the Purview portal. Anything else is shown as Microsoft writes it, for example `User:MicrosoftTeams`. |
| Rule Count             | How many retention rules belong to this policy.                                                         |
| Retention Action       | What happens to content when the retention period ends, taken from the first rule attached to the policy. |
| Retention Duration     | How long content is retained before that action applies, taken from the same rule. Shows **Unlimited** when the rule has no duration set. |
| Restrictive Retention  | Whether Preservation Lock is set on the policy.                                                          |
| Created By             | The account that created the policy.                                                                    |
| When Changed UTC       | When the policy was last modified, in UTC.                                                              |

The Extended Info flyout also breaks **Scoped Locations** out into its individual location fields, and adds the policy's comment and creation date.

{% hint style="danger" %}
Preservation Lock cannot be undone. Once it is set on a policy, nobody, including a Global Administrator, can disable or delete that policy, remove locations from it, or shorten its retention period. Locations can still be added and the retention period extended, but nothing can be taken back. **Disable Policy** and **Delete Policy** will fail against a locked policy.

Microsoft does not offer this setting in the Purview portal at all, specifically to guard against it being applied by accident. In the CIPP deploy drawer, turn on **Apply Preservation Lock (permanent)** and confirm **I understand this cannot be undone** to request the lock for the policy in every selected tenant. Templates, baselines and standards never apply it, and the API that edits a policy refuses it. See [Preservation Lock](https://learn.microsoft.com/purview/retention-preservation-lock) for Microsoft's guidance.
{% endhint %}

{% hint style="info" %}
**Scoped Locations** is worked out from which location fields the policy actually returns populated, rather than from Microsoft's own **Workload** field: Workload is a fixed list of every location a retention policy can ever target, not what this particular policy covers. **Create template based on policy** captures the policy's current locations when it builds the template, so the result stays deployable.
{% endhint %}

## Table Actions

<table><thead><tr><th>Action</th><th>Description</th><th data-type="checkbox">Bulk Action Available</th></tr></thead><tbody><tr><td>Create template based on policy</td><td>Saves the selected policy and its retention rule as a retention policy template so it can be redeployed to other tenants. For a retention label policy that publishes several labels, the template keeps every label by name; deploying it publishes the labels the policy in the target tenant is missing and leaves the ones it already publishes in place. Any other policy with more than one rule cannot be captured. Greyed out for Teams, Viva Engage, and Copilot policies.</td><td>false</td></tr><tr><td>Enable Policy</td><td>Switches the selected policy on. Greyed out when the policy is already enabled.</td><td>true</td></tr><tr><td>Disable Policy</td><td>Switches the selected policy off, leaving it in place but not retaining. Greyed out when the policy is already disabled.</td><td>true</td></tr><tr><td>Delete Policy</td><td>Permanently removes the selected policy and the rules belonging to it.</td><td>true</td></tr><tr><td>More Info</td><td>Opens the Extended Info flyout with the full details for the selected row.</td><td>false</td></tr></tbody></table>

{% include "../../../../.gitbook/includes/feature-request.md" %}
