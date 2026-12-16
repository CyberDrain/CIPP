# Sensitivity Label Policies

A sensitivity label only appears in users' apps once a label policy publishes it to them. Each policy names the labels it publishes, the users and groups that get them, and settings such as whether users must label their documents and emails and which label is applied by default. This page lists the label policies in the selected tenant, so you can see which labels reach whom and whether labelling is mandatory.

## Table Details

| Column | Description |
| ------ | ----------- |
| Name | The policy name. |
| Labels | The labels the policy publishes, in the order users see them in their apps. A sublabel is shown under its parent, such as `Confidential / All Employees`, so two sublabels with the same name stay apart. When a policy publishes a sublabel of a label group, Microsoft adds the label group to the policy as well, so the group is listed too. |
| Scope | Who gets the labels: `All users`, `All users except 2` (people left out of an all-users policy), `All groups`, a count such as `1 user or group` or `3 users and groups`, or `No users or groups`. |
| Users Must Label Documents And Emails | Whether users must apply a label to their documents and emails. |
| Default Label For Documents | The label applied to new documents. Empty when there is none. |
| Status | Whether the policy has reached users: `Distributed`, `Being distributed to users (can take up to 24 hours)`, `Distribution not started yet` (a policy just created), `Distribution failed` or `Being deleted`. Any other status is shown as Microsoft reports it. |

The Extended Info flyout adds the comment, the policy's priority, the users and groups by name (and those left out), and every setting the policy holds:

| Field | Meaning |
| ----- | ------- |
| Emails Exempt From Mandatory Labelling | Outlook does not make users label emails, even when labelling is mandatory. |
| Default Label For Emails | The label applied to new emails. `None` means no default for emails. |
| Users Give Reason To Remove Or Lower Label | Users must give a reason before they remove a label or choose a lower one. |
| Users Must Label Meetings | Users have to label meeting invitations in Outlook and Teams. |
| Default Label For Meetings | The label applied to new meetings. |
| Power BI Label Required, Power BI Default Label | The same two settings for Power BI content. |
| Emails Take Label Of Attachments | An unlabelled email takes the highest label of its attachments, applied (`Automatic`) or suggested (`Recommended`). |
| Send Label Activity To Auditing | `False` stops Office apps sending label activity to Microsoft 365 auditing. |
| Show Track And Revoke Button | `False` removes the Track & Revoke button from the sensitivity menu. |
| Hide Highlighted Sensitive Content | Office apps stop highlighting the content that led them to recommend a label. |
| Hide Label Name On Sensitivity Bar | Office apps show only the label's icon and colour on the window title bar. |
| Other Settings | Any other setting on the policy, as its name and value. |

A setting that is empty is not set on the policy. When a user is in more than one policy, the settings of the policy with the highest priority apply.

Changes to a policy, including the ones below, can take up to 24 hours to reach users' apps.

## Table Actions

<table><thead><tr><th>Action</th><th>Description</th><th data-type="checkbox">Bulk Action Available</th></tr></thead><tbody><tr><td>Create template based on policy</td><td>Saves the policy as a <a href="label-policy-templates.md">sensitivity label policy template</a>: its labels and default labels by name, its settings, and the audience only when the policy publishes to all users. The answer says what was left out.</td><td>true</td></tr><tr><td>Retry distribution</td><td>Greyed out unless the policy reports a distribution problem, such as <code>Distribution failed</code>: a policy that is distributed, being distributed, or not started yet cannot be retried. Asks Microsoft to send the policy to users again. Microsoft advises retrying one policy at a time and only when needed.</td><td>false</td></tr><tr><td>Delete Policy</td><td>Permanently removes the selected policy. Users lose its labels in their apps within 24 hours, unless another policy also publishes them. Labels already on documents and emails stay on them.</td><td>true</td></tr><tr><td>More Info</td><td>Opens the Extended Info flyout with the full details for the selected row.</td><td>false</td></tr></tbody></table>

{% include "../../../../.gitbook/includes/feature-request.md" %}
