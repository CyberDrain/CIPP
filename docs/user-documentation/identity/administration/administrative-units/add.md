---
description: Create an administrative unit and give it its first members
---

# Add Administrative Unit

This page creates an administrative unit in the selected tenant. Set the unit's name, who can see its members, how membership is kept and whether management is restricted, then, for an assigned unit, pick its first users, groups and devices. Units are listed and managed on the [README.md](README.md "mention") page.

## Unit Details

| Field                 | Description                                                                                                                                                                                                                    |
| --------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| Display Name          | The name of the administrative unit. Required.                                                                                                                                                                                 |
| Description           | A description of the unit.                                                                                                                                                                                                     |
| Membership visibility | **Public** lets anyone in the tenant see the members. **Hidden** limits that to the unit's members and to roles scoped to the unit. Defaults to Public.                                                                         |
| Membership type       | **Assigned** means members are added by hand. **Dynamic** means members come from a rule, and needs Entra ID P1. Defaults to Assigned.                                                                                          |
| Membership rule       | Appears only when **Membership type** is Dynamic, and is then required. The rule that selects the unit's members, for example `(user.department -eq "Sales")`. A rule selects users or devices, not both, and groups cannot be added dynamically. |
| Restricted management | When turned on, only admins with a role scoped to this unit can change the users, groups and devices in it. Off by default.                                                                                                     |

{% hint style="warning" %}
Restricted management cannot be turned off later. Once it is on, tenant-wide admins, including Global Administrators, can no longer change the objects in the unit, and neither can CIPP, whose access is tenant-wide.
{% endhint %}

## Members

This section appears only when **Membership type** is Assigned. A dynamic unit takes its members from its rule instead. Both pickers are optional, so you can create an empty unit and add members later with **Add Members** on the list page.

| Field           | Description                                                                                                     |
| --------------- | --------------------------------------------------------------------------------------------------------------- |
| Users or groups | The users and groups to add to the unit. Adding a group adds the group itself, not its members.                 |
| Devices         | The devices to add to the unit, shown by name and operating system.                                             |

The unit is created even if a member cannot be added. Any member that fails is reported in the results alongside the new unit.

{% include "../../../../../.gitbook/includes/feature-request.md" %}
