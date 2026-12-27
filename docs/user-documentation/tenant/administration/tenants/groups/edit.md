# Edit Tenant Group

Tenant groups let you organise your tenants into named collections that can be targeted elsewhere in CIPP. The Edit Tenant Group page is where you create a new group or change an existing one. Every group is one of two types: **Static**, where you choose the member tenants by hand, or **Dynamic**, where membership is resolved automatically from rules you define. The Group Type you select controls which settings appear on the rest of the page.

Users whose role cannot manage tenant groups can open this page to view a group, but cannot save changes. They can still add or remove a single tenant from that tenant's [Edit Tenant](../../../manage/edit.md) page.

## Properties

These settings apply to every group, regardless of type.

| Setting           | Description                                                                                                                                                                                 |
| ----------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Group Name        | The name for the group. Required, and must be at least two characters long. `AllTenants`, `Exported Template`, `Template Tenant` and `Excluded onboarded tenants` are reserved and refused. |
| Group Description | An optional description recording the purpose of the group.                                                                                                                                 |
| Group Type        | Choose Static to pick member tenants by hand, or Dynamic to build membership from rules. This choice determines which settings appear below.                                                |

The **Excluded onboarded tenants** group is managed by tenant onboarding, so its name, description and type are locked and only its members can be changed. Remove tenants from it to return them to your All Tenants standards and baselines.

## Static Group Members

Shown when Group Type is set to Static.

Select one or more tenants from the picker to make up the group. A static group contains exactly the tenants you choose here and does not change until you edit it.

## Dynamic Group Rules

Shown when Group Type is set to Dynamic. A dynamic group has no fixed member list; instead, CIPP evaluates the rules you define and includes every tenant that matches.

| Setting                                | Description                                                                                                                                                                                                                     |
| -------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Exclude Partner Tenant from this group | When enabled, your own partner tenant is kept out of the group even if it would otherwise match the rules.                                                                                                                      |
| Rule Logic                             | Determines how multiple rules combine. AND requires a tenant to match every rule to be included; OR includes a tenant that matches any single rule.                                                                             |
| Rules                                  | Each rule is made up of a Property, an Operator, and a Value. Add as many rules as you need and remove any you no longer want. The operators and the type of value input available change depending on the property you select. |

## Rule Properties

The following properties can be used to build dynamic membership rules. The value input and the operators available depend on the property selected.

Equals and Not Equals compare against one value; pick In or Not In to match any of several values. A rule saved earlier with several values under Equals or Not Equals is evaluated, and shown when the group is opened, as In or Not In.

| Property                     | Description                                                                                                           | Value Input                                                              | Available Operators                                                                    |
| ---------------------------- | --------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------ | -------------------------------------------------------------------------------------- |
| Available License            | Matches tenants that have the selected licence available.                                                             | Licence dropdown                                                         | Equals, Not Equals, In, Not In                                                         |
| Available Service Plan       | Matches tenants that have the selected service plan available.                                                        | Service plan dropdown                                                    | Equals, Not Equals, In, Not In                                                         |
| Delegated Access Status      | Matches tenants by how you have access to them.                                                                       | Dropdown: Granular Delegated Admin Privileges or Direct Tenant           | Equals, Not Equals, In, Not In                                                         |
| Member of Tenant Group       | Matches tenants that belong, or do not belong, to another tenant group, letting you compose groups from other groups. | Dropdown of existing tenant groups (dynamic groups are labelled as such) | In, Not In                                                                             |
| Custom Variable              | Matches tenants by the value of a custom variable.                                                                    | Variable Name and Expected Value fields                                  | Equals, Not Equals, Contains, Does Not Contain                                         |
| GDAP Relationship Age (days) | Matches tenants by how many days old their GDAP relationship is.                                                      | Number of days                                                           | Greater Than, Greater Than or Equal, Less Than, Less Than or Equal, Equals, Not Equals |
| Mail Provider                | Matches tenants by the mail provider the Domain Analyser detects for their default domain.                            | Dropdown of mail providers, including any added on [mail-providers.md](../../../../cipp/settings/mail-providers.md "mention"), plus Unknown | Equals, Not Equals                                                                     |

## How Dynamic Membership Is Evaluated

CIPP re-evaluates dynamic groups on a schedule and updates their membership automatically. When it does:

* Rules are combined using the Rule Logic setting (AND or OR).
* GDAP Relationship Age is measured from the activation date of the tenant's oldest active GDAP relationship, so the age does not reset when a newer or replacement relationship is later accepted. Terminated and expired relationships are ignored. Tenants with no active GDAP relationship are never matched by an age rule, so direct tenants will not fall into a "younger than" group.
* Mail Provider uses the latest [Domain Analyser](../../../standards/domains-analyser/README.md "mention") result for the tenant's default domain. Tenants whose default domain has not been analysed yet are left out of the evaluation and keep their current membership until a result exists.
* Custom Variable rules leave a tenant out of the evaluation when its variables cannot be read, so it keeps its current membership instead of being treated as having no variables.
* Member of Tenant Group rules are resolved against current group membership, so a group can build on the results of another group.
* Saving or deleting a custom variable updates the groups with a Custom Variable rule on it straight away, without waiting for the schedule. A group that builds on one of those groups through a Member of Tenant Group rule follows at the next scheduled run.

## Saving

Select Save to write your changes. For a static group this stores the member list you selected; for a dynamic group it stores the rule set and logic, and membership is resolved automatically from that point forward.

## Group Variables

Shown below the group settings once the group has been saved. Group variables are custom variables that apply to every tenant in the group, used in templates as `%variablename%` exactly like [global-variables.md](../global-variables.md "mention"). They let you change one setting for a set of tenants without copying a template: give the template a variable with a safe global value, then set a different value on a group for the tenants that need it.

A tenant takes the most specific value available: its own variable first, then a group variable, then the global variable.

If a tenant is in more than one group that sets the same variable to different values, CIPP cannot tell which one should win, so it uses the global value for that tenant and logs a warning naming the groups. The tenant's Custom Variables list shows these as Conflict. Set the variable on the tenant itself to choose a value, or keep the groups from overlapping. When you add a variable that another group already sets, the Add Variable dialog warns you. Lists that every one of those groups adds to the inherited list, rather than replacing it, are combined instead.

Group variables are part of the group, so anyone who can edit the group can change them: the same **Tenant.Groups.ReadWrite** permission and unrestricted tenant access described on [README.md](README.md "mention"). Deleting a group deletes its variables. Group variables cannot be used in dynamic group rules: a Custom Variable rule only reads global and tenant variables.

{% include "../../../../../../.gitbook/includes/feature-request.md" %}
