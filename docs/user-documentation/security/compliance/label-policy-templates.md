---
hidden: true
noIndex: true
---

# Sensitivity Label Policy Templates

A sensitivity label policy template holds a label policy in CIPP rather than in a tenant: the policy's name, the labels it publishes and its settings. Templates get here in two ways: capture one from a live policy with **Create template based on policy** on the [Sensitivity Label Policies](label-policies.md) page, or save a template written by hand through the API.

## Action Buttons

<details>

<summary>Deploy Label Policy</summary>

Opens a drawer that deploys a label policy template to one or more tenants.

| Field | Description |
| ----- | ----------- |
| Select Tenants | The tenants to deploy to. Pick them one by one: All Tenants cannot be used. |
| Select a template (optional) | Picks a saved template and fills **Parameters (JSON)** with it. |
| Parameters (JSON) | The template as JSON. Required. An example is shown in the field until you type into it. |

</details>

## What a template holds

| Part | How it is held |
| ---- | -------------- |
| Name | The name of the label policy. One template describes one policy, and a policy is recognised by its name. |
| Comment | The policy's comment, when it has one. |
| Labels | Each label by its display name, and a sublabel with its parent's display name, such as `All Employees` under `Confidential`. Labels are held by name rather than by the tenant's label ID, so the template means the same labels in any tenant. They are listed in the order users see them. Label groups are not held: Microsoft publishes a group by itself with its first sublabel and refuses a change that names a group. |
| Audience | `All` when the policy publishes to all users and nothing narrows that, otherwise nothing (see below). |
| Settings | Only the settings in the table below. A default label is held by name, like the labels. |

### The audience

A template either publishes to all users or leaves the audience out:

- **All users.** Kept only when the source policy publishes to all users without exclusions, administrative units, adaptive scopes, Microsoft 365 groups or other locations.
- **Left out.** For every other policy. Such a template can update an existing policy of the same name but cannot create one. When it is saved, CIPP says which parts of the audience it left out.

Named users and groups are never copied, because they differ in every tenant. People excluded from an all-users policy are never dropped silently: such a policy is saved without an audience, so the template can never publish to people the source policy left out.

### Settings

| Setting | Meaning | Licence notes |
| ------- | ------- | ------------- |
| `mandatory` | Users must label documents and emails. | |
| `disablemandatoryinoutlook` | Outlook does not make users label emails. | |
| `defaultlabelid` | Default label for documents. | |
| `outlookdefaultlabel` | Default label for emails, or `None`. | |
| `requiredowngradejustification` | Users give a reason to remove or lower a label. | |
| `attachmentaction` | Emails take the label of their attachments: `Automatic` or `Recommended`. | |
| `enableaudit`, `enablerevokeguisupport`, `disableshowsensitivecontent`, `hidebarbydefault` | Office app behaviour, as described on the Sensitivity Label Policies page. | |
| `teamworkmandatory`, `teamworkdefaultlabelid` | Labelling of meetings in Outlook and Teams. | Microsoft 365 E5 or Purview Suite, plus Teams Premium. |
| `powerbimandatory`, `powerbidefaultlabelid` | Labelling of Power BI content. | Power BI with sensitivity labels turned on. |

Business Premium covers creating and publishing labels and label policies.

## Capturing a policy

**Create template based on policy** reads the policy and the tenant's labels again before saving, so the template matches the policy as it is now. The answer says what was left out, one sentence each:

- the audience, when it is not plain all users;
- settings CIPP does not carry, by name only;
- labels that no longer exist or are being deleted.

A capture is refused, and nothing is saved, when:

- the policy is being deleted;
- a default label is not one of the policy's own labels, so it cannot be held by name;
- none of the policy's labels can be held by name.

If another template already describes a policy with the same name, the template is still saved and CIPP warns you. Keep one template per policy.

## Deploying a template

For each tenant, CIPP reads the tenant's labels and label policies, then makes at most one change:

- **The policy does not exist.** CIPP creates it for all users, with the template's labels and settings. Only a template whose audience is all users can do this. A template without an audience writes nothing and says so.
- **The policy exists.** CIPP adds the labels the policy does not publish yet and sets the settings that differ from the template, in one change. A policy that already matches is left as it is, and the answer says nothing was written.

A deploy only adds. It never removes a label, clears a setting or changes who an existing policy publishes to. Labels and settings the policy has beyond the template stay as they are, and the answer names them. To remove a label or a setting, change the policy in Purview.

Nothing is written to a tenant, and the answer says why, when:

- a label the template names does not exist in the tenant or is being deleted. Deploy the labels first, for example from a sensitivity label template;
- the policy is being deleted;
- the template is for all users and the policy publishes to fewer people: named users or groups, exclusions, Microsoft 365 groups, administrative units or adaptive scopes. CIPP never widens who gets a policy's labels.

Default labels are matched by name in each tenant, so they always point at that tenant's own labels. A template that names a label group should list the group's sublabels instead: Microsoft publishes the group with them, and CIPP leaves the group itself out.

The answer warns, without stopping the deploy, when the template turns on mandatory labelling and:

- the policy has no default label for emails and emails are not exempt, so users must pick a label for every email;
- every label in the policy is for emails only, so users cannot label documents.

Users get the change within 24 hours. A policy that is still being distributed can be deployed to again. A label may be published by more than one policy; a user in several policies gets the settings of the one with the highest priority.

## In a baseline

Add the **Sensitivity Label Policy Template** standard to a baseline and pick a template. Add the standard once for each template; each one grades its own policy. The standard needs a Microsoft Purview Information Protection licence in the tenant; tenants without it are skipped.

Each run grades the tenant's policy of the same name from CIPP's cache of the tenant's labels and label policies, not from the tenant directly. The standard is compliant when the policy publishes every label the template names and has every setting the template states. Labels and settings the policy has beyond the template are not graded and are never removed. A policy that is still being distributed is graded the same way.

When the policy is not compliant, the row says why:

- **The policy does not exist.** With remediation on, CIPP creates it for all users. Only a template whose audience is all users can do this; for a template without an audience the row says the policy is missing and nothing is written.
- **Labels or settings differ.** The row lists them. With remediation on, CIPP adds the missing labels and sets the differing settings in one change, exactly as a deploy does. Mandatory labelling is only turned on when the template says so.
- **A label does not exist yet.** The row names the label and nothing is written. Deploy the label first, for example with the Sensitivity Label Template standard. Once the label exists and the cache has refreshed, the next run publishes it. On a new tenant this usually means the policy is published on the second run.
- **The policy is being deleted**, or **the template is for all users and the policy publishes to a restricted audience** (named users or groups, exclusions, Microsoft 365 groups, administrative units or adaptive scopes). Nothing is written; change the policy in Purview.

After a change, the row shows compliant once the cache has refreshed and the next run confirms it. Because the standard works from the cache, a change made in the tenant since the last cache refresh is not seen until the next refresh; with remediation on, the template's values are written over it.

Keep one template per label policy. When two templates in a tenant's baselines describe the same policy, both rows report it and nothing is written. If a sensitivity label template also creates or changes this policy (its policy settings), remove those settings from the label template so only one standard manages the policy.

## Table Details

| Column | Description |
| ------ | ----------- |
| Name | The name of the label policy the template describes. |
| Comment | The policy's comment. |
| GUID | The template's ID in CIPP. |

The Extended Info flyout adds the labels, the audience and the settings.

## Table Actions

<table><thead><tr><th>Action</th><th>Description</th><th data-type="checkbox">Bulk Action Available</th></tr></thead><tbody><tr><td>Delete Template</td><td>Deletes the template from CIPP. Label policies in tenants are not changed.</td><td>false</td></tr><tr><td>More Info</td><td>Opens the Extended Info flyout with the full details for the selected row.</td><td>false</td></tr></tbody></table>

{% include "../../../../.gitbook/includes/feature-request.md" %}
