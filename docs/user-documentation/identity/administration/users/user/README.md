# View Individual User

This page brings together everything CIPP knows about a single user, and is where most investigation starts before an action is taken. The header shows the user's display name along with their user principal name, object ID and creation date, each of which can be copied, and a **View in Entra** button that opens the same account in the Microsoft Entra admin center. The display name is also a switcher, opening the tenant's user list so you can move to another account without going back to the Users table: see [entity-switcher.md](../../../../shared-features/entity-switcher.md "mention"). The header also shows the user's last successful sign-in, interactive or not, with the exact date and time on hover. It reads **No successful sign-in recorded** when Microsoft holds none, which also covers an account last used before December 2023, and it is left out on tenants without Microsoft Entra ID P1 or higher. The **Actions** menu in the header offers the same [#table-actions](../#table-actions "mention") available from the Users list, minus the ones that navigate elsewhere: View User and Edit User are reachable from the tabs instead.

Apart from the profile photo, the MFA method controls and the role removal action described below, everything on this page is read only. Use the Edit User tab to change the account.

## Tabs

{% content-ref url="edit.md" %}
[edit.md](edit.md)
{% endcontent-ref %}

{% content-ref url="exchange.md" %}
[exchange.md](exchange.md)
{% endcontent-ref %}

{% content-ref url="onedrive-shortcuts.md" %}
[onedrive-shortcuts.md](onedrive-shortcuts.md)
{% endcontent-ref %}

{% content-ref url="../../bec/case.md" %}
[case.md](../../bec/case.md)
{% endcontent-ref %}

{% content-ref url="conditional-access.md" %}
[conditional-access.md](conditional-access.md)
{% endcontent-ref %}

{% content-ref url="intune-assignments.md" %}
[intune-assignments.md](intune-assignments.md)
{% endcontent-ref %}

## User Details

The card on the left holds the account's directory properties. The work, contact and address sections only show the fields that have a value, and display a short placeholder when the account has none of them.

| Field                                                       | Description                                                                 |
| ----------------------------------------------------------- | --------------------------------------------------------------------------- |
| Profile photo                                               | The user's Entra ID photo, or their initials when no photo is set.          |
| Account Enabled                                             | Whether the account is currently able to sign in.                           |
| Synced from AD                                              | Whether the account is synchronised from on-premises Active Directory.      |
| Hard Deletion Protection                                    | Whether Microsoft Entra hard deletion protection (preview) is turned on.    |
| Display Name                                                | The name shown throughout Microsoft 365.                                    |
| Email Address                                               | The addresses on the account, taken from its proxy addresses.               |
| User Principal Name                                         | The sign-in name for the account.                                           |
| Licenses                                                    | The licences currently assigned. A note is shown when the account has none. |
| Job Title, Company Name, Department, Manager                | The account's work information.                                             |
| Mobile Phone, Business Phones                               | The contact numbers on the account.                                         |
| Street Address, City, Postal Code, Country, Office Location | The account's address information.                                          |

{% hint style="info" %}
Buttons below the photo change or remove it. Uploads must be JPEG or PNG and no larger than 4 MB, and the new photo appears as soon as it has been written to Entra ID.
{% endhint %}

## OneDrive

Below the user details, a card shows how much of the user's OneDrive storage is in use against their quota, and **Open OneDrive** opens it in a new tab. The usage reads N/A when the user has no OneDrive, which is usually an account whose OneDrive has not been set up yet, and **Could not load OneDrive usage** when the lookup fails for any other reason. The card is only shown to CIPP users with SharePoint site read permissions.

## Latest Logon

The most recent sign-in recorded for the user, shown as success or failure along with the address it came from and the application that was signed in to. Expanding the entry adds the client app used, the operating system or browser detected, the MFA method used and any additional detail Entra recorded against the result. When the sign-in carries location data, the expanded view also plots it on a map alongside the city, state and country or region.

**More Sign-In Logs** opens a dialog with the user's last 50 sign-ins, listing the time, result, IP address, client app, target resource, error code and location for each. The location is a button that opens a map of where the sign-in came from.

{% hint style="info" %}
Sign-in logs require Microsoft Entra ID P1 or higher. Without it this card reports an error rather than data, and the same applies to the Applied Conditional Access Policies card, which is built from the same sign-in record.
{% endhint %}

## Latest Changes

The most recent change in the Microsoft Entra audit log that involves the user, whether it was made to their account or made by them, along with who made it. Expanding the entry lists the five newest changes from the last 30 days.

**View Audit Log** opens a dialog with every change in the selected period. The buttons above the table switch between the last 1, 7, and 30 days, and the dialog opens on 7 days. The **Relation** column shows whether the user was the target of the change, the one who made it, or both. The **Changes to this user**, **Changes made by this user**, and **Changes to their own account** filters narrow the list to one of those. **More Info** on a row shows which properties changed, with the old and new value, followed by the full audit record.

{% hint style="info" %}
Microsoft Entra keeps audit events for 30 days, or 7 days on tenants without Microsoft Entra ID P1 or higher, so older changes are not available here.
{% endhint %}

## Applied Conditional Access Policies

The Conditional Access policies that applied successfully during the sign-in shown above. This is a record of one sign-in rather than a list of every policy targeting the user, so a policy that did not apply on that occasion will not appear here. Expanding an entry shows the grant controls and session controls the policy enforced, and the conditions that were satisfied.

The card reports separately when the sign-in applied no policies at all and when no policy data is available.

{% hint style="info" %}
To see how a policy would behave for this user rather than how one behaved on a single sign-in, use the [conditional-access.md](conditional-access.md "mention") tab.
{% endhint %}

## Multi-Factor Authentication Devices

Every authentication method registered against the account, other than the password itself. Each entry names the method type and the detail that distinguishes it, and shows when the method was last used where Graph reports it.

| Method                                 | Shown alongside the method name                                                                                                         |
| -------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------- |
| Microsoft Authenticator                | The device name registered with the app.                                                                                                |
| Microsoft Authenticator (passwordless) | The device name. This registration type has been retired by Graph but still appears on users who registered before the two were merged. |
| Phone                                  | The number and which slot it occupies, such as mobile, alternate mobile or office.                                                      |
| Passkey (FIDO2)                        | The key's model, or its name where no model is reported.                                                                                |
| Software OATH token                    | The name given to the registration. Any app producing time-based codes appears here, not just Microsoft Authenticator.                  |
| Hardware OATH token                    | The token's serial number, which Graph only returns when the device relationship is expanded.                                           |
| Email                                  | The address used for verification.                                                                                                      |
| Windows Hello for Business             | The name of the registration.                                                                                                           |
| Platform credential                    | The name, or the platform where no name is set.                                                                                         |
| Temporary Access Pass                  | When the pass expires, or expired. See below for the status it shows.                                                                  |
| QR code                                | Nothing further, as Graph returns only the identifier and last used date.                                                               |
| External provider                      | The name of the registration.                                                                                                           |

A method type CIPP does not yet recognise still appears, labelled with the type name Graph returned.

A Temporary Access Pass shows whether it can still be used. The status reads **Active** while the pass is usable, and otherwise gives the reason it is not: **Expired**, **Not yet valid**, **Already used**, or **Disabled by policy**. The expanded view adds when the pass is valid from, when it expires, its lifetime in minutes, and whether it is one-time use.

Two markers can appear on a method:

| Marker           | Meaning                                                                                                                        |
| ---------------- | ------------------------------------------------------------------------------------------------------------------------------ |
| User default     | The method matches the user's chosen second factor.                                                                            |
| System-preferred | The method matches the one Microsoft would select while system-preferred multifactor authentication is enabled for the tenant. |

Both preferences are held against a method type rather than an individual registration, so every method of a preferred type carries the marker. A mobile number backs both SMS and voice, for example, so it is marked for either.

Expanding a method shows its device name, app version, creation date and the underlying Graph method type.

### Managing methods

The bin icon on a method removes that single registration, leaving the user's other methods intact.

**Set Default MFA Method** sets the user's preferred second factor. The list only offers preferences the user can actually satisfy, drawn from what they have registered: Microsoft Authenticator push, an authenticator app or hardware token code, SMS, and voice calls to the mobile, alternate mobile or office number. Methods such as passkeys, Windows Hello for Business, email and Temporary Access Pass cannot be a default second factor, so a user registered only with those has the button disabled.

Both controls require user write permissions.

{% hint style="warning" %}
While system-preferred multifactor authentication is enabled, Microsoft selects the strongest registered method at sign-in and the user's chosen default is not used.
{% endhint %}

## Memberships

Two cards list what the account belongs to, each showing a count in its header.

**Groups** lists the groups the user is a member of, with the group name, its types, and whether it is security enabled and mail enabled. The row action opens the [edit.md](../../groups/edit.md "mention") page for that group, where the membership itself can be changed.

**Admin Roles** lists the directory roles assigned to the user, with the role name and description. The row action removes the user from that role, and requires role write permissions.

## Managed Devices

The Intune managed devices registered to this user, matched on their user principal name. Each row shows the device name, operating system, OS version and management type, and the row action opens the [device.md](../../../../endpoint/mem/devices/device/README.md "mention") page. The card reports separately when the user has no managed devices and when the device lookup failed.

{% include "../../../../../../.gitbook/includes/feature-request.md" %}
