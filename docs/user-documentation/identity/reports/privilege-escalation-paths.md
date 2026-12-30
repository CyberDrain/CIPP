# Privilege Escalation Paths

This report lists the ways someone in the selected tenant can gain privileged Entra ID access they do not already hold, one row per path. Use it to find the people, groups, apps, and outside organisations that are one step away from an administrator role, and to decide which of those steps should be closed.

A path is only listed when it leads somewhere new: an owner who is already a member of the group, or someone who already holds Global Administrator, is left out. The exception is a partner tenant, where the report also lists everyone who already holds an escalation role in customer tenants through GDAP, because that access does not show as a role in the partner tenant itself.

The same roles count as escalation roles everywhere in the report, in the tenant itself and through GDAP: Global Administrator and the roles that can be used to become one, such as Application Administrator or Privileged Role Administrator. A role outside that list, such as Global Reader or Exchange Administrator, is not listed as GDAP access.

User Administrator and Groups Administrator are treated differently. They can add members to any group that is not role-assignable, so their holders are listed only when the tenant has such a group in a path: one that holds a privileged role, one whose members can activate membership of a group that does, or a GDAP group in a partner tenant.

## Action Buttons

<details>

<summary>Grouped by user / Per path</summary>

Switches the table between two views. **Grouped by user**, the default, shows each person, application, or group once, with a count of their paths; open **More Info** on a row to see each path and act on it. **Per path** lists every path on its own row.

</details>

## Filters

| Filter                          | Shows                                                                                     |
| ------------------------------- | ----------------------------------------------------------------------------------------- |
| Critical paths                  | Paths that lead to control of the whole tenant.                                           |
| Partner and other organisations | Access held through GDAP, by your partner tenant or by another organisation.              |
| Group and app owners            | People who own a group or app registration that holds privileged access.                  |
| Unprotected groups              | Groups in a role path that are not role-assignable.                                       |
| Administrator roles             | Holders of an escalation role or a group management role in the tenant.                   |

## Table Details

| Column                        | Description                                                                                                                                                                      |
| ----------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Severity                      | **Critical** when the path leads to control of the whole tenant, otherwise **High**.                                                                                             |
| Principal Display Name        | Who can use the path: a user, an application, a group, or a group in another organisation's tenant.                                                                              |
| Principal User Principal Name | The sign-in name, for users.                                                                                                                                                     |
| Principal Type                | User, ServicePrincipal (an application), or Group. A group in another tenant shows as Partner (GDAP) when it belongs to your partner tenant, otherwise as Foreign (likely GDAP). |
| Path                          | Per path view only. The kind of path. See the list below.                                                                                                                        |
| Through                       | The group, app registration, or role the path goes through.                                                                                                                      |
| Reaches                       | The roles or permissions at the end of the path. **Tenant takeover** means the path can be used to gain or grant any access in the tenant. |
| Explanation                   | Per path view only. What the holder can do, in a sentence.                                                                                                                       |
| Path Count                    | Grouped view only. How many paths the holder has.                                                                                                                                |
| Path Types                    | Grouped view only. The kinds of path the holder has. **Through** and **Reaches** then list everything across those paths, and **Severity** is the highest among them.           |

The **Path** column holds one of these values:

| Path                      | Meaning                                                                                                                                                                                                     |
| ------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Group owner               | Owns a group that holds a privileged role. An owner can add themselves or anyone else to the group.                                                                                                         |
| Unprotected group         | A group that holds a privileged role, or whose members can activate membership of one that does, and is not role-assignable. Its owners and anyone who manages groups or users can add members to it.       |
| App owner                 | Owns an app registration whose app holds a privileged role or a permission that can be used to gain more access. An owner can add a secret or certificate to the app and act as it.                         |
| Administrator role        | Holds an escalation role without being a Global Administrator: one that can be used to take over the tenant, such as Privileged Role Administrator.                                                         |
| Group management role     | Holds User Administrator or Groups Administrator in a tenant that has an unprotected group in a path. **Reaches** lists what those groups lead to, and **Explanation** names the groups.                    |
| Partner access (GDAP)     | A group in your partner tenant holds an escalation role in this tenant. Whoever is added to that group gets the role here.                                                                                     |
| Other organisation (GDAP) | A group in another organisation's tenant holds an escalation role in this tenant. Its members cannot be seen or changed from this tenant.                                                                      |
| GDAP group member         | Shown for a partner tenant. A member of a group that holds an escalation role in customer tenants through GDAP. **Reaches** lists each role and the number of customer tenants it applies to.                  |
| Unprotected GDAP group    | Shown for a partner tenant. A group whose members get an escalation role in customer tenants, and that is not role-assignable.                                                                                 |
| GDAP group owner          | Shown for a partner tenant. Owns a group whose members get an escalation role in customer tenants.                                                                                                             |

{% hint style="warning" %}
The report covers Entra ID directory roles and application permissions. It does not follow paths through Exchange Online role groups, Azure resource roles, or the owners of an enterprise application (only the owners of its app registration are checked). It does not chain several steps together: it does not list, for example, which app owners a User Administrator could reset the password of.
{% endhint %}

{% hint style="info" %}
**Sync** refreshes the roles, role assignments, groups, app registrations, app permissions, and GDAP relationships this report is built from together, which can take a few minutes for larger tenants.
{% endhint %}

## Table Actions

Each path only offers the action that closes it. In the grouped view the remove actions are on the paths listed under **More Info**. An unprotected group, and a group in another tenant that holds a role here, have no action: review the group or the GDAP relationship itself. A remove action is greyed out when you do not have permission to make that change, and its confirmation notes that the report shows the change after the next sync.

<table><thead><tr><th>Action</th><th>Description</th><th data-type="checkbox">Bulk Action Available</th></tr></thead><tbody><tr><td>View User</td><td>Opens the user's page. Greyed out for applications and groups.</td><td>false</td></tr><tr><td>Remove role</td><td>Shown on <strong>Administrator role</strong> and <strong>Group management role</strong> rows. Removes the role assignment the row describes. Tenants with Privileged Identity Management ask for a justification first; in a tenant without Entra ID P2 the role membership is removed directly.</td><td>false</td></tr><tr><td>Remove application owner</td><td>Shown on <strong>App owner</strong> rows. Removes the person as an owner of the app registration, so they can no longer add a secret or certificate to it.</td><td>false</td></tr><tr><td>Remove group owner</td><td>Shown on <strong>Group owner</strong> and <strong>GDAP group owner</strong> rows. Removes the person as an owner of the group, so they can no longer add members to it.</td><td>false</td></tr><tr><td>Remove group member</td><td>Shown on <strong>GDAP group member</strong> rows. Removes the person from the group, so they lose the roles it gives them in customer tenants.</td><td>false</td></tr><tr><td>More Info</td><td>Opens the Extended Info flyout with the full details for the selected row.</td><td>false</td></tr></tbody></table>

{% include "../../../../.gitbook/includes/feature-request.md" %}
