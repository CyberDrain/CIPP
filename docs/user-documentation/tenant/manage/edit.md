# Edit Tenant

This page shows the details CIPP holds for the currently selected tenant, along with the tenant-specific settings you can change: its alias and group membership, its custom variables, its offboarding defaults, and its vacation defaults.

{% hint style="info" %}
A specific tenant must be selected. With All Tenants selected, the page prompts you to choose a tenant instead.
{% endhint %}

## Tenant Details

Read-only details pulled from the tenant. Use the refresh button in the card header to fetch current values. Any field without a value is hidden rather than shown empty.

| Field             | Description                                                                                 |
| ----------------- | ------------------------------------------------------------------------------------------- |
| Display Name      | The tenant's name as recorded in Entra ID.                                                  |
| Tenant ID         | The tenant's directory ID.                                                                  |
| Default Domain    | The tenant's default domain name.                                                           |
| Created           | When the tenant was created.                                                                |
| Address           | The tenant's registered address, combining street, city, state, postal code and country.    |
| Business Phone    | The business phone number recorded for the tenant.                                          |
| Technical Contact | The addresses Microsoft uses for technical notifications.                                   |
| On-Premises Sync  | The time of the last directory synchronisation, or Disabled where the tenant is cloud-only. |

## Edit Tenant Properties

Changes made here are saved with **Save Changes** and apply immediately across CIPP.

| Field        | Description                                                                                                                                                            |
| ------------ | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Tenant Alias | A custom name shown in place of the tenant's display name throughout CIPP. Useful where the registered organisation name differs from the name you know the client by. |
| Add Group    | Adds the tenant to a static tenant group. Groups the tenant already belongs to, and dynamic groups, are not offered.                                                   |

The group list below shows each group's Name, Description, Group Type and whether its membership can be changed here. Use the Remove action to take the tenant out of a group. This is also how you return a tenant to your All Tenants standards and baselines after onboarding placed it in **Excluded onboarded tenants**. Dynamic groups cannot be removed here because membership is determined by the group's own rules.

Anyone who can edit the tenant can add it to a static group or remove it. A role limited to particular tenants is offered those groups by name only, without their members or description. The exception is a group that a custom role uses in its **Allowed Tenants** or **Blocked Tenants**, or a group whose members feed a dynamic group used that way. Changing those changes who can access the tenant, so they are shown as locked unless your own role has unrestricted tenant access or names that group.

## Custom Variables

Custom variables are key-value pairs holding information specific to this tenant, applied to templates in standards using the format `%variablename%`. For example, you may need to set a client's RMM site ID. A variable set here takes precedence over a [tenant group variable](../administration/tenants/groups/edit.md#group-variables) or [global-variables.md](../administration/tenants/global-variables.md "mention") variable of the same name.

{% hint style="warning" %}
Where a variable is used in a template deployed through Standards, give it a global value as well as the per-tenant values. A variable defined only on some tenants is left unresolved on the rest, which causes the deployment to fail for those tenants. See [global-variables.md](../administration/tenants/global-variables.md "mention") for how this failure appears.
{% endhint %}

Use **Add Variable** to create one. The name picker offers variables already defined elsewhere, so reusing an existing name is easier than retyping it, and the type is set to match the existing definition. Reserved names and names already defined on this tenant are rejected.

### Table Details

| Column        | Description                                                                                                                                                                                                           |
| ------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Row Key       | The variable name, used in templates as `%variablename%`.                                                                                                                                                             |
| Value         | The value substituted into templates for this tenant.                                                                                                                                                                 |
| Scope         | Where the value comes from. Tenant is a variable defined only on this tenant, Group is inherited from a tenant group, Global is inherited from the global list, and Overridden is a tenant value replacing an inherited one of the same name. Conflict means two of the tenant's groups set different values, so the global value is used instead. |
| Groups        | For a Group or Conflict row, the tenant groups that set the variable.                                                                                                                                                  |
| Variable Type | How the value is written into a template. String is the default and reproduces the original behaviour. Number, Boolean, and JSON are written as raw JSON values, so a numeric setting receives 300 rather than "300". List is entered one value per line and expands into one entry per value where it is used in a list, such as a Conditional Access policy's exclusions. Collection is a List that also repeats the list entry holding it, once per value. See [global-variables.md](../administration/tenants/global-variables.md "mention"). |
| Description   | The optional note recorded against the variable.                                                                                                                                                                      |

### Table Actions

<table><thead><tr><th>Action</th><th>Description</th><th data-type="checkbox">Bulk Action Available</th></tr></thead><tbody><tr><td>Edit</td><td>Changes the value, type, or description of the variable. Greyed out on inherited rows: global and tenant group variables cannot be edited from a tenant, only overridden.</td><td>false</td></tr><tr><td>Override for this tenant</td><td>Gives an inherited variable a value that applies only to this tenant. Greyed out unless the row has a Global, Group, or Conflict scope.</td><td>false</td></tr><tr><td>Revert to inherited value</td><td>Removes this tenant's own value so the tenant group or global value applies again. Greyed out unless the row has an Overridden scope.</td><td>false</td></tr><tr><td>View usage</td><td>Opens a flyout listing every tenant the variable is defined on, its value and type in each place, and a warning where the same name has been given different types. A value left on a tenant that has since been removed from CIPP is marked <strong>Removed tenant</strong>, is not counted as in use, and has a delete button, available to users with access to all tenants.</td><td>false</td></tr><tr><td>Delete</td><td>Deletes the variable from this tenant. Greyed out on inherited and overridden rows, which use Revert to inherited value instead.</td><td>true</td></tr></tbody></table>

{% hint style="info" %}
**Test Variables** shows how a piece of text resolves for this tenant before you put it in a template. Enter text containing variables, such as `mail+%initialdomainprefix%@example.com`, and the result shows it with this tenant's values filled in. Text that is valid JSON is escaped the way templates are, and variables the tenant does not have are left as typed.

If you want to see how to combine Custom Variables and Tenant Groups to provide a way to "graduate" tenants through standards, see [#using-custom-variables-to-manage-standards-templates](../../../demos/tutorials.md#using-custom-variables-to-manage-standards-templates "mention").
{% endhint %}

## Tenant Offboarding Defaults

These settings pre-select the offboarding options used when a user in this tenant is offboarded, and they take precedence over the defaults configured at user level. They set the starting position for the offboarding run rather than performing any action themselves, so each option can still be changed at the time of offboarding.

The card shows which defaults are in use. **Using User Defaults** means the tenant has none of its own: offboarding starts from the user-level defaults and the switches on this page are not used. **Using Tenant Defaults** means the tenant has its own, so an option that is off here starts off even if it is on at user level. A tenant can have its own defaults with every option off.

| Setting                                       | Description                                                                                                              |
| --------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------ |
| Convert to Shared Mailbox                     | Converts the leaver's mailbox to a shared mailbox so colleagues can be granted access to it.                             |
| Remove from all groups                        | Removes the user from every group they are a member of.                                                                  |
| Remove group ownership                        | Removes the user as owner of every group they own. The replacement owner is chosen in the wizard itself.                 |
| Remove all admin roles                        | Removes every Entra directory role the user holds, PIM assignments included. The last Global Administrator is never removed. |
| Remove manager | Clears the user's manager, so they drop out of the organisational chart in Teams and Outlook. |
| Hide from Global Address List                 | Hides the mailbox so it no longer appears in address lists.                                                              |
| Remove Licenses                               | Removes all licences assigned to the user.                                                                               |
| Cancel all calendar invites                   | Cancels meetings the user organised so attendees are not left with orphaned invitations.                                 |
| Revoke all sessions                           | Invalidates existing sign-in sessions and refresh tokens, signing the user out everywhere.                               |
| Remove users mailbox permissions              | Removes the permissions the user held over other mailboxes.                                                              |
| Remove users calendar permissions             | Removes the permissions the user held over other calendars.                                                              |
| Remove all Rules                              | Deletes the inbox rules on the user's mailbox, including any forwarding rules.                                           |
| Reset Password                                | Sets the account password to a new random value.                                                                         |
| Keep copy of forwarded mail in source mailbox | Where forwarding is configured during offboarding, retains a copy of each forwarded message in the leaver's mailbox.     |
| Delete User                                   | Deletes the user account.                                                                                                |
| Wipe Mobile Devices (account data only)       | Wipes the Exchange account data from the leaver's registered mobile devices, without removing the devices themselves.    |
| Remove all Mobile Devices                     | Removes the mobile devices registered against the user.                                                                  |
| Disable Sign in                               | Blocks the account from signing in while leaving it in place.                                                            |
| Remove all MFA Devices                        | Removes the user's registered authentication methods.                                                                    |
| Remove Teams Phone DID                        | Releases the phone number assigned to the user in Teams.                                                                 |
| Clear Immutable ID                            | Clears the immutable ID, which is needed where the account is to be rematched or moved out of directory synchronisation. |
| Disable OneDrive Sharing Links                | Disables the sharing links the user created from their OneDrive.                                                         |
| Out of Office Message                         | The automatic reply set on the leaver's mailbox. Left blank, automatic replies are not touched. CIPP `%variable%` tokens, such as `%tenantname%` and this tenant's custom variables, stay literal in the editor and are resolved when the offboarding runs. See [offboarding-wizard.md](../../identity/administration/offboarding-wizard.md "mention"). |

**Copy leavers' OneDrive to a document library** pre-selects a SharePoint site, document library and optional folder for the offboarding wizard's OneDrive copy. A library belongs to one tenant, so this default is only offered here and not in your personal defaults. See the OneDrive copy notes on [offboarding-wizard.md](../../identity/administration/offboarding-wizard.md "mention").

**Assign licences to leavers** pre-selects licences for the offboarding wizard's **Assign licences** option, for example one that keeps the mailbox archive. They are kept when **Remove Licenses** is on. Licences are listed from this tenant, so this default is only offered here and not in your personal defaults.

The tenant's saved defaults are applied in full, so an empty Out of Office message here is applied too, and a message saved in your own defaults is not used for this tenant.

Under **Send results to**, choose where the outcome of an offboarding run is reported: Webhook, E-mail, PSA, or Push notification.

To clear the defaults for this tenant, use **Reset All to Off** and then **Save Changes**. Offboarding then falls back to the user-level defaults.

## Tenant Vacation Defaults

These settings pre-fill the [add-vacation-schedule.md](../../identity/administration/vacation-mode/add-vacation-schedule.md "mention") wizard for this tenant. They set the starting position only, so each option can still be changed for an individual vacation. Select **Save Changes** to store them.

| Setting                                            | Description                                                                                                                                    |
| -------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------- |
| Conditional Access policies to exempt              | The Conditional Access policies the wizard starts with selected for exclusion. Read from this tenant, with a refresh option on the list.       |
| Create temporary travel policy by default          | Starts the wizard with the temporary travel policy switched on.                                                                                |
| Add users' usage location to the travel destinations | Starts the wizard with each user's usage location added to the travel destinations, so they can still sign in from home.                      |
| Exclude users from location-based alerts by default | Starts the wizard with the location-based audit log alert exclusion switched on.                                                              |

{% include "../../../../.gitbook/includes/feature-request.md" %}
