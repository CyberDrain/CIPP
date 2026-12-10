---
hidden: true
noIndex: true
---

# Sensitivity Label Policy Templates

A sensitivity label policy template holds a label policy in CIPP rather than in a tenant: the policy's name, the labels it publishes and its settings. Templates get here in two ways: capture one from a live policy with **Create template based on policy** on the [Sensitivity Label Policies](label-policies.md) page, or save a template written by hand through the API.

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
