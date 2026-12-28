---
description: View information on all mailboxes in your Microsoft 365 tenants.
---

# Mailboxes

This page lists the Exchange Online mailboxes in the selected tenant and is the starting point for mailbox administration. Alongside creating shared mailboxes, it carries the per-mailbox actions that would otherwise need Exchange Online PowerShell: permissions, archives, holds, quotas, conversions and calendar processing.

## Action Buttons

<details>

<summary>Add Shared Mailbox</summary>

Creates a shared mailbox in the selected tenant.

| Field        | Description                                                                              |
| ------------ | ---------------------------------------------------------------------------------------- |
| Display Name | The name shown in the address list. Required.                                            |
| Username     | The part before the @ symbol. Required.                                                  |
| Domain       | The domain used after the @ symbol, chosen from the tenant's verified domains. Required. |
| Alias        | Optional. A short unique name for the mailbox, with no @ or spaces. Only needed when the username is already the name of another mailbox, such as the same person's mailbox on a different domain, which otherwise makes creation fail. The email address is still the username and domain. |

**Create Shared Mailbox** submits the form. Once a mailbox has been created the button changes to **Create Another Mailbox** and the form clears, keeping the domain you chose so several mailboxes can be created in succession.

</details>

<details>

<summary>Bulk Add Shared Mailboxes</summary>

Creates several shared mailboxes at once in the currently selected tenant, from a CSV file or from rows entered by hand. Only available with a single tenant selected: under **All Tenants** the drawer shows a warning and the button stays disabled.

**Download Example CSV** gives a file with the header row and two sample mailboxes showing what each column expects. The columns are the same fields as Add Shared Mailbox, `displayName`, `username` and `domain`, and all three are required. Replace the sample rows with your own before uploading, or delete them from the preview. **Add Shared Mailbox Manually** opens a dialog with the same fields, with the domain chosen from the tenant's verified domains, for adding one row at a time.

Every row appears in the **Shared Mailbox Preview** table, where it can be checked and removed before submitting. Rows missing a display name, username or domain are flagged above the table and block **Create Shared Mailboxes** until they are fixed or removed. **Create Shared Mailboxes** sends the rows one at a time and the results panel reports each mailbox separately. A row whose address already exists, or whose domain is not verified in the tenant, is rejected by Exchange and shown as an error, and the other rows still go through. The table refreshes afterwards; when it is reading cached data the new mailboxes appear after the next sync.

</details>

## Filters

| Filter                              | Shows                                                                                                                    |
| ----------------------------------- | ------------------------------------------------------------------------------------------------------------------------ |
| View User Mailboxes                 | Mailboxes belonging to a licensed user.                                                                                  |
| View Shared Mailboxes               | Shared mailboxes.                                                                                                        |
| View Room Mailboxes                 | Room resource mailboxes.                                                                                                 |
| View Equipment Mailboxes            | Equipment resource mailboxes.                                                                                            |
| View Archive-Enabled Mailboxes      | Mailboxes with an online archive.                                                                                        |
| View Auto Expanding Archive Enabled | Mailboxes with auto-expanding archiving in effect, whether that comes from the organisation setting or from the mailbox. |
| View Priority Accounts              | Mailboxes marked as Microsoft 365 priority accounts.                                                                     |

## Table Details

| Column                     | Description                                                                                             |
| -------------------------- | ------------------------------------------------------------------------------------------------------- |
| Display Name               | The name shown throughout Microsoft 365 and in the address list.                                        |
| Recipient Type Details     | The kind of mailbox: `UserMailbox`, `SharedMailbox`, `RoomMailbox`, `EquipmentMailbox` and so on.       |
| Priority Account           | Whether the account is marked as a priority account. Cached data shows the mark as of the last sync.     |
| UPN                        | The user principal name of the account the mailbox belongs to.                                          |
| Primary Smtp Address       | The address mail is sent from and delivered to by default.                                              |
| Additional Email Addresses | Every secondary SMTP address on the mailbox, comma separated. The primary address is not repeated here. |
| Storage Used In Bytes      | How much of the mailbox is in use, taken from Microsoft 365 usage reporting for the last seven days.    |
| Archive Enabled            | Whether an online archive exists for the mailbox.                                                       |
| Archive Size               | How much of the online archive is in use. Zero for a mailbox with no archive.                           |

{% hint style="info" %}
**Storage Used In Bytes** and **Archive Size** come from usage reporting rather than from the mailbox itself, so they are only present when the table is reading cached data.
{% endhint %}

The row flyout and the page filters expose further properties, most usefully **Auto Expanding Archive** and **Auto Expanding Archive Scope**. Auto-expanding archiving can be switched on for the whole organisation or for a single mailbox, and the organisation setting wins, so the scope tells you which of the two is responsible: `Organization`, `Mailbox`, or `None` when it is off.

## Table Actions

<table><thead><tr><th>Action</th><th>Description</th><th data-type="checkbox">Bulk Action Available</th></tr></thead><tbody><tr><td>Bulk Add Mailbox Permissions</td><td>Grants other users access to the selected mailbox(es). <code>Full Access</code>, <code>Send As</code>, and <code>Send On Behalf</code> are each granted to their own list of users, and automapping (which makes Outlook add the mailbox on its own) is on by default for <code>Full Access</code>.</td><td>true</td></tr><tr><td>Bulk Add Calendar Permissions</td><td>Gives the selected users the same permission level on the calendar of every selected mailbox, from <code>Availability Only</code> up to <code>Owner</code>. With <code>Editor</code>, <strong>Delegate with private item access</strong> also lets them see private items. <strong>Send notification</strong> emails each user about the share, for the Availability Only, Limited Details, Reviewer, and Editor levels only.</td><td>true</td></tr><tr><td>Exchange Settings</td><td>Opens the <a data-mention href="../../identity/administration/users/user/exchange.md">exchange.md</a> for the mailbox's user, which shows the mailbox settings and where existing permissions can be changed or removed.</td><td>false</td></tr><tr><td>Research Compromised Account</td><td><p>Opens the <a data-mention href="../../identity/administration/bec/case.md">case.md</a> investigation for the account, which analyses indicators of compromise:</p><ul><li>Sign-in patterns</li><li>Mail rules</li><li>Suspicious activities</li></ul></td><td>false</td></tr><tr><td>Send MFA Push</td><td>Opens a dialog showing the user's registered MFA methods and sends a push notification to Microsoft Authenticator on confirm. If Authenticator push is not registered but a code-based method is, asks for a typed OTP code to verify instead. Confirm is disabled if neither is registered.</td><td>true</td></tr><tr><td>Convert Mailbox</td><td>Converts the mailbox to a different type: <code>User Mailbox</code>, <code>Shared Mailbox</code>, <code>Room Mailbox</code> or <code>Equipment Mailbox</code>. Picking <code>Shared Mailbox</code> warns when the mailbox or its archive is over 50 GB, or it is on litigation hold, as it then needs to keep a licence.</td><td>true</td></tr><tr><td>Enable Online Archive</td><td>Creates the online archive for the mailbox. Greyed out on a mailbox that already has one. In a bulk run, a selected mailbox that already has an archive is reported as already enabled rather than as a failure.</td><td>true</td></tr><tr><td>Set Retention Policy</td><td>Applies one of the tenant's messaging records management retention policies to the selected mailbox(es).</td><td>true</td></tr><tr><td>Enable Auto-Expanding Archive</td><td>Switches on auto-expanding archiving for the mailbox, letting the archive grow beyond its initial quota. Greyed out on a mailbox with no online archive, and cannot be undone once enabled.</td><td>true</td></tr><tr><td>Set Global Address List Visibility</td><td>Hides or shows the mailbox in the Global Address List. Changes can take up to 72 hours to appear.</td><td>true</td></tr><tr><td>Set Priority Account</td><td>Marks the account as a Microsoft 365 priority account, or removes the mark. Microsoft allows 250 priority accounts; the mark shows in security reports with Defender for Office 365, and stronger mail filtering for marked accounts needs Plan 2.</td><td>true</td></tr><tr><td>Set Focused Inbox</td><td>Turns Focused Inbox on or off for the mailbox, overriding the tenant-wide setting for that user. Greyed out on anything other than a user or shared mailbox.</td><td>true</td></tr><tr><td>Start Managed Folder Assistant</td><td>Runs the managed folder assistant against the mailbox, which applies its retention settings immediately rather than waiting for the next scheduled run.</td><td>true</td></tr><tr><td>Delete Mailbox</td><td>Deletes the mailbox and the account it belongs to.</td><td>true</td></tr><tr><td>Set Copy Sent Items for Delegated Mailboxes</td><td>Controls whether mail sent as, or on behalf of, the mailbox is also saved to its Sent Items. Greyed out on anything other than a user or shared mailbox.</td><td>true</td></tr><tr><td>Set Litigation Hold</td><td>Places the mailbox on litigation hold for a number of days, or indefinitely if left blank, and can disable an existing hold. Greyed out on a mailbox whose licence does not include litigation hold.</td><td>true</td></tr><tr><td>Set Retention Hold</td><td>Suspends the processing of retention policies for the mailbox, or lifts an existing retention hold.</td><td>true</td></tr><tr><td>Set Mailbox Locale</td><td>Sets the mailbox language and regional format, for example <code>en-US</code>, which also names the default folders.</td><td>true</td></tr><tr><td>Set Mailbox Time Zone</td><td>Sets the time zone of the mailbox and of its working hours. Existing calendar items are not moved; use <strong>Migrate Calendar Time Zone</strong> for that.</td><td>true</td></tr><tr><td>Set Working Hours</td><td>Sets the <strong>Working days</strong>, <strong>Working hours start</strong> and <strong>Working hours end</strong> of the mailbox, in the mailbox's own time zone. The start and end are chosen from half-hour times between 00:00 and 23:30.</td><td>true</td></tr><tr><td>Migrate Calendar Time Zone</td><td>Moves the mailbox to a new time zone, for example from Pacific Standard Time to British Columbia Standard Time. Choose the <strong>Current time zone</strong> and the <strong>New time zone</strong>: the mailbox and its working hours are set to the new zone, and future meetings the mailbox organises move to it at the same local time. Attendees receive a meeting update. Recurring meetings are not moved by Microsoft yet and need updating in Outlook. Where Microsoft has not yet rolled calendar migration out to the tenant or mailbox, the action fails without changing the mailbox and is safe to run again later.</td><td>true</td></tr><tr><td>Set Custom Attributes</td><td>Sets one or more of the mailbox's Custom Attributes 1 to 15. Choose each attribute from a dropdown and enter a value, adding more rows for further attributes. A blank value clears that attribute, and attributes you do not add are left as they are. Greyed out for a mailbox synced from on-premises while Exchange is still managing its attributes there.</td><td>true</td></tr><tr><td>Set Max Send/Receive Size</td><td>Sets the largest message the mailbox can send and receive, from 1 to 150MB. Either can be left blank to leave it unchanged.</td><td>true</td></tr><tr><td>Set Send Quota</td><td>Sets the size at which the mailbox is blocked from sending, for example <code>10GB</code>.</td><td>true</td></tr><tr><td>Set Send and Receive Quota</td><td>Sets the size at which the mailbox is blocked from both sending and receiving.</td><td>true</td></tr><tr><td>Set Quota Warning Level</td><td>Sets the size at which the user is warned that the mailbox is filling up.</td><td>true</td></tr><tr><td>Set Calendar Processing</td><td>Configures how a resource handles booking requests: automatic processing and acceptance, conflict and recurrence rules, booking window and duration limits, what is kept of the original request, and the response text sent back. Greyed out on anything other than a room or equipment mailbox.</td><td>true</td></tr><tr><td>More Info</td><td>Opens the Extended Info flyout with the full details for the selected row.</td><td>false</td></tr></tbody></table>

## Anonymised Reports

Microsoft 365 has a tenant-wide setting that conceals user names in usage reports, replacing them with pseudonyms rather than user principal names. That stops CIPP matching the usage data back to the mailboxes, so every mailbox reports zero storage used. Where CIPP sees that, it shows a warning above the table.

The fix is on the tenant, not in CIPP. Enabling the **Enable Usernames instead of pseudo anonymised names in reports** standard turns the setting off, after which the data needs syncing again to restore the figures.

{% include "../../../../.gitbook/includes/feature-request.md" %}
