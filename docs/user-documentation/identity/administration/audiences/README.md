---
description: Rule-based group membership kept in step across tenants
hidden: true
noIndex: true
---

# Audiences

An audience is a set of rules that decides who belongs in a group, such as "licensed members", "admins without phishing-resistant MFA" or "Windows devices". CIPP evaluates the rules in each tenant and keeps one security group in step with them: it adds the users, devices or groups that match and, unless you turn it off, removes the ones that no longer do.

Audiences cover what Entra dynamic groups cannot: rules on MFA registration and methods, admin roles, sign-in activity, risk, mailbox settings and Intune compliance, and tenants without Entra ID P1, where dynamic groups are not available. One audience is written once and applied to every tenant it is deployed to.

Audiences are stored in CIPP, so the list is the same whichever tenant is selected. Open the page from the **Audiences** tab on the [Groups](../groups/README.md "mention") page.

## Deploying an audience

Audiences are only deployed through a baseline. Add the **Audience** standard to a baseline, pick the audience, and assign the baseline to the tenants that should have the group. Each baseline run evaluates the audience against CIPP's cached tenant data, creates the group the first time, and from then on adds and removes members. Alignment shows who would join and leave before remediation is turned on.

The standard has two settings that override the audience's own for that baseline: **Adopt an existing group** and **Re-create the group if it has been deleted**. Leave them on **Use the audience's setting** to follow the audience.

Tenants without the licence a rule needs (for example Entra ID P1 for sign-in activity, or Exchange Online for mailbox properties) are shown as skipped for missing licences rather than failing.

## Action Buttons

<details>

<summary>Add Audience</summary>

Opens the audience editor. See [Editing an audience](#editing-an-audience).

</details>

<details>

<summary>Browse Catalog</summary>

Lists the audiences in the community template repositories CIPP knows about, and imports the one you pick, along with any audiences its rules use. No GitHub integration is needed to import from public repositories.

</details>

## Table Details

| Column                    | Description                                                                                            |
| ------------------------- | ------------------------------------------------------------------------------------------------------ |
| Name                      | The audience's name, which is also the group's name in every tenant.                                  |
| Description               | The audience's description, which is also the group's description.                                    |
| Group Type                | Security group or mail-enabled security group.                                                        |
| Adopt Existing            | Whether an existing group with the audience's name is taken over.                                      |
| Recreate If Missing       | Whether the group is created again after it is deleted.                                                |
| Max Removal Percent       | The most members one run may remove, when **Limit removals per run** is on.                            |
| Tenants                   | How many of the selected tenants have the audience's group.                                            |
| Synced / Source           | Whether the audience came from, or was saved to, a GitHub repository, and which one.                  |

### Actions

| Action         | Description                                                                                                                                                                                  |
| -------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| View Group     | Opens the audience's group in the selected tenant. Shown when a single tenant is selected and the group exists there.                                                                        |
| Find Groups    | Opens the Groups page searched by the audience's name. Shown when All Tenants or a tenant group is selected.                                                                                |
| Edit Audience  | Opens the editor.                                                                                                                                                                             |
| Save to GitHub | Saves the audience to a repository CIPP can write to. Audiences it uses in its rules are saved with it. Shown when the GitHub integration is set up.                                        |
| Delete Audience | Deletes the audience. Groups it created stay in each tenant, and baselines that use it report it as missing. An audience other audiences use in their rules cannot be deleted until it is removed from them. |

Groups an audience manages are marked on the Groups page.

## Editing an audience

### Start from

When adding an audience, **Start from** fills in a ready-made audience that you can save as is or change first. Each entry shows the licence its rules need. The list includes licensed users, members, guests, new starters, users synced from on-premises, cloud-only members, users not registered for MFA, users with weak MFA only, admins without phishing-resistant MFA, eligible admins, inactive users, stale guests, risky users, users with non-compliant devices, shared mailboxes that can sign in, Windows and Entra joined devices, stale and non-compliant devices, and role-assignable or synced security groups.

### Name and description

The audience's name becomes the group's name in each tenant, and its description becomes the group's description. The name is fixed once the audience is saved, because templates and policies find the audience's group in each tenant by that name. To use a different name, create a new audience. Renaming the group in a tenant does not lose it: the audience keeps managing it under its new name, but templates that name the group by the audience's name no longer find it.

### Who is in the audience

Turn on **Users**, **Devices** or **Groups** to write rules for that kind of member. One audience can hold all three, and the group's members are everyone who matches any section.

Each section is a list of conditions. Choose whether members must match **All of these** or **Any of these**, and use **Add group of conditions** to combine both, for example "enabled AND (in Sales OR in Marketing)". Every condition has an opposite, such as **does not equal** or **is not a member of**, so there is no separate "not" switch.

| Condition kind         | What it checks                                                                                                                                                                                                                       |
| ---------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| User properties        | Directory attributes such as department, job title, country, usage location, manager, employee data, extension attributes 1 to 15 and on-premises attributes, plus account state, creation date and password age.                 |
| Licences and services  | Licences assigned, or service plans that are active. Service plans a licence turns off do not count.                                                                                                                              |
| Authentication         | MFA registration, registered MFA methods and per-user MFA state.                                                                                                                                                                     |
| Sign-in and risk       | Last sign-in and last successful sign-in, risk level and risk state.                                                                                                                                                                  |
| Admin roles            | Active admin roles, and roles a user is eligible for through PIM. Roles held through a group count.                                                                                                                                  |
| Mailbox                | Mailbox type, forwarding, hidden from address lists, litigation hold, archive, auditing and retention policy.                                                                                                                        |
| Devices                | For users, the operating systems and compliance states of their Intune devices. For devices, the device's own properties: name, operating system, join type, management, compliance, last sign-in, Autopilot group tag and Intune details. |
| Groups                 | For groups, name, email address, visibility, role-assignable, synced from on-premises and creation date. A groups section only adds plain security groups.                                                                         |
| Member of group or audience | Membership or ownership of other groups, written as a group name, a group id or a `%variable%`, or another audience picked from the list. **is a member of** includes nested membership; **is a direct member of** does not. |

Values are picked from a list where the set is fixed (countries, languages, licences, roles, MFA methods) and suggested from the selected tenant's data where values repeat, such as departments or job titles.

**Always include these users** adds named users whatever the rules say, even when **Users** is off. Enter a user principal name, or a display name that exactly one member user in the tenant has. Tenant variables such as `%tenantfilter%` work here. A name that matches nobody in a tenant is skipped there.

### Owners

**Owners** sets the group's owners, entered the same way as **Always include these users**. **Add owners by rule** makes users who match a separate rule owners too. A group can have at most 100 owners; when more match, the first 100 become owners. Owners are removed when they stop matching only if **Remove members who no longer match** is on, and the last owner is never removed.

### Group type

**Group kind** is a security group or a mail-enabled security group. **Role-assignable** makes a security group that can be assigned Entra roles. Mail-enabled and role-assignable groups only hold users. Both settings are fixed once the audience is saved.

### Existing groups

| Setting                                     | Description                                                                                                                                                                                  |
| ------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Adopt an existing group with the same name  | Takes over a group that already has the audience's name, so you can move from a hand-maintained or dynamic group. Only happens when exactly one group has the name; a dynamic group becomes assigned. |
| Re-create the group if deleted              | Creates the group again if someone deletes it. CIPP only creates a group when no group in the tenant has the audience's name.                                                               |

When neither applies, the baseline reports why the group could not be managed instead of creating a second group with the same name.

### Removing members

| Setting                             | Description                                                                                                                              |
| ----------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------- |
| Remove members who no longer match  | On by default. Turn off to only ever add members.                                                                                        |
| Allow emptying the group            | On by default. Turn off to stop a run that would remove every member, for example when a rule or the tenant's data goes wrong.          |
| Limit removals per run              | Off by default. When on, a run that would remove more than **Max % removed per run** of the group's members changes nothing and reports the run instead. |

### Preview

**Preview** shows who the rules include in the tenant selected at the top of the page, using CIPP's cached data. It lists each member type with the objects that match and why, and when editing a saved audience it shows who would join and leave. Select a single tenant to use it.

{% hint style="info" %}
Audiences read CIPP's cached tenant data, which the baseline refreshes before it runs. A change made in the tenant moments ago may not be reflected until the next run.
{% endhint %}

## GitHub and baseline export

Audiences can be imported from the community catalog with **Browse Catalog**, saved to a GitHub repository with **Save to GitHub** when the GitHub integration is set up, and they appear in the template library. Exporting a baseline that uses an audience includes the audience and any audiences its rules refer to.
