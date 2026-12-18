# Privileged Access Report

This report lists everyone who holds a privileged Entra ID directory role in the selected tenant, one row per person or application. It includes people who hold a role through a group: a group that has been given a role is replaced in the list by its members, so the report shows who actually has the access and not just the name of the group.

A role counts as privileged when it is on CIPP's privileged role list or when Microsoft marks it as privileged in the tenant. These are the same roles the **Privileged roles only** filter shows on [README.md](../administration/roles/README.md "mention").

## Filters

| Filter                 | Shows                                                                                  |
| ---------------------- | -------------------------------------------------------------------------------------- |
| Users only             | People, leaving out applications and groups.                                           |
| Global Administrators  | Everyone who holds, or can activate, the Global Administrator role.                    |
| Permanent access       | Holders with at least one privileged role that is always active and has no end date.   |
| Access through a group | Holders who get at least one role from a group, as a member or through PIM for Groups. |
| Service principals     | Applications that hold a privileged role.                                              |

## Table Details

| Column               | Description                                                                                                                                                                                                                                                                                             |
| -------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Display Name         | The name of the user, application, or group.                                                                                                                                                                                                                                                            |
| User Principal Name  | The sign-in name, for users.                                                                                                                                                                                                                                                                            |
| Principal Type       | User, ServicePrincipal (an application), or Group. A group is only listed under its own name when its members cannot be shown: it has none, or it is a partner's GDAP group in another tenant, which shows as Partner (GDAP) or Foreign (likely GDAP). Unknown means the holder no longer exists.      |
| Roles                | Every privileged role the holder has, however it is held.                                                                                                                                                                                                                                               |
| Role Count           | How many privileged roles **Roles** lists.                                                                                                                                                                                                                                                              |
| Held Through         | How the roles reach the holder: **Direct** (assigned to them), **Group member** (a member of a group that holds the role), or **Eligible group member** and **Eligible group owner** (can join or own that group through PIM for Groups).                                                               |
| Groups               | The groups the access comes from, where it comes from a group.                                                                                                                                                                                                                                          |
| Assignment Types     | **Permanent** (always active, no end date), **Active** (active until an end date), **Eligible** (must be activated first), or **ActivatedFromEligible** (currently activated). Members of a group that holds a role get the same assignment type and end date as the group.                            |
| Has Permanent Access | Yes when at least one role is permanent.                                                                                                                                                                                                                                                                |

The Extended Info flyout adds a **Roles held** table with one line per role: how it is held, the group it comes from, the assignment type, the scope (the whole directory or one administrative unit), and the end date.

{% hint style="warning" %}
The current owners of a group that holds a role are not listed, although an owner can add members to it. The report also only covers Entra ID directory roles: Exchange Online role groups, Azure resource roles, and Microsoft Purview roles are held elsewhere and are not included.
{% endhint %}

{% hint style="info" %}
**Sync** refreshes the roles, role assignments, and groups this report is built from together, which can take a few minutes for larger tenants. Access through PIM for Groups is only shown for tenants licensed for Privileged Identity Management.
{% endhint %}

## Table Actions

<table><thead><tr><th>Action</th><th>Description</th><th data-type="checkbox">Bulk Action Available</th></tr></thead><tbody><tr><td>View User</td><td>Opens the user's page. Greyed out for applications and groups.</td><td>false</td></tr><tr><td>View Role Assignments</td><td>Opens <a data-mention href="../administration/roles/README.md">README.md</a> showing only the roles assigned to this holder. Greyed out when every role comes from a group.</td><td>false</td></tr><tr><td>More Info</td><td>Opens the Extended Info flyout with the full details for the selected row.</td><td>false</td></tr></tbody></table>

{% include "../../../../.gitbook/includes/feature-request.md" %}
