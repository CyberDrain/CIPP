---
description: This page displays information about the user's Exchange settings.
---

# Exchange Settings

This page brings together the mailbox side of a user's account: the mailbox's own settings, who has access to it, what it has access to, the rules and sender lists it carries, and the forwarding and automatic reply configuration. The header carries the same details as the [.](./ "mention") tab, with an **Actions** menu that acts on this mailbox.

{% hint style="info" %}
When the account has no mailbox, the page reports that rather than showing empty cards, with a **Show Details** button that reveals the underlying Exchange error. The usual cause is that the account is not licensed for Exchange Online.
{% endhint %}

## Actions

The **Actions** menu acts on this mailbox. Some entries are greyed out rather than hidden when they do not apply, so the menu always shows the same list and the state of the mailbox decides what can be run. The whole menu is unavailable until the mailbox details have loaded.

| Action                                      | Description                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                               |
| ------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Bulk Add Mailbox Permissions                | Grants other users `Full Access`, `Send As`, or `Send on Behalf` on this mailbox, with an automapping option for `Full Access`.                                                                                                                                                                                                                                                                                                                                                                                                                                                                            |
| Bulk Add Calendar Permissions               | Gives the users you choose a permission level on this mailbox's calendar, from `Availability Only` up to `Owner`. With `Editor`, **Delegate with private item access** also lets them see private items. **Send notification** emails each user about the share, for the Availability Only, Limited Details, Reviewer, and Editor levels only.                                                                                                                                                                                                                                                             |
| Send MFA Push                               | Opens a dialog listing the user's registered MFA methods and sends a push notification to Microsoft Authenticator on confirm, a quick way to confirm you are speaking to the right person. If Authenticator push is not registered but a code-based method is, asks for a typed OTP code to verify instead. Confirm is disabled when neither is available.                                                                                                                                                                                                                                                |
| Convert Mailbox                             | Converts the mailbox to a User, Shared, Room, or Equipment mailbox.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                        |
| Enable Online Archive                       | Turns on the archive mailbox. Greyed out once the mailbox has an archive.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                 |
| Set Retention Policy                        | Applies one of the tenant's retention policies to the mailbox.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                            |
| Enable Auto-Expanding Archive               | Allows the archive to grow beyond its initial quota. Greyed out until the archive is enabled, and it cannot be turned off again.                                                                                                                                                                                                                                                                                                                                                                                                                                                                          |
| Set Global Address List Visibility          | Hides the mailbox from the Global Address List, or shows it again.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                        |
| Set Focused Inbox                           | Turns Focused Inbox on or off for this mailbox, overriding the tenant-wide setting. Greyed out for anything other than a user or shared mailbox.                                                                                                                                                                                                                                                                                                                                                                                                                                                          |
| Start Managed Folder Assistant              | Runs the assistant against the mailbox so retention settings and archiving are applied without waiting for the next scheduled pass.                                                                                                                                                                                                                                                                                                                                                                                                                                                                       |
| Delete Mailbox                              | Deletes the mailbox.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                      |
| Set Copy Sent Items for Delegated Mailboxes | Controls whether mail sent as, or on behalf of, this mailbox is also copied into its Sent Items. Greyed out for anything other than a user or shared mailbox.                                                                                                                                                                                                                                                                                                                                                                                                                                             |
| Set Litigation Hold                         | Places the mailbox on litigation hold for a chosen number of days, or lifts an existing hold with the **Disable Litigation Hold** switch. Greyed out when the mailbox is not licensed for litigation hold.                                                                                                                                                                                                                                                                                                                                                                                                |
| Set Retention Hold                          | Places the mailbox on retention hold, or lifts one with the **Disable Retention Hold** switch.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                            |
| Set Mailbox Locale                          | Sets the mailbox language and regional format, for example `en-GB` or `da-DK`.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                            |
| Set Mailbox Time Zone                       | Sets the time zone of the mailbox and of its working hours. Existing calendar items are not moved; use **Migrate Calendar Time Zone** for that.                                                                                                                                                                                                                                                                                                                                                                                                                                                           |
| Set Working Hours                           | Sets the **Working days**, **Working hours start**, and **Working hours end** of the mailbox, in the mailbox's own time zone. The start and end are chosen from half-hour times between 00:00 and 23:30.                                                                                                                                                                                                                                                                                                                                                                                                   |
| Migrate Calendar Time Zone                  | Moves the mailbox to a new time zone, for example from Pacific Standard Time to British Columbia Standard Time. Choose the **Current time zone** and the **New time zone**: the mailbox and its working hours are set to the new zone, and future meetings the mailbox organises move to it at the same local time. Attendees receive a meeting update. Recurring meetings are not moved by Microsoft yet and need updating in Outlook. Where Microsoft has not yet rolled calendar migration out to the tenant or mailbox, the action fails without changing the mailbox and is safe to run again later. |
| Set Custom Attributes                       | Sets one or more of the mailbox's Custom Attributes 1–15. Choose each attribute from a dropdown, enter a value, and use **Add attribute** if you need more than one. Leave a value blank to clear that attribute; anything you do not add is left as it is. Greyed out when the mailbox is synced from on-premises and Exchange is still managing those attributes on-premises. Also available as a bulk action on the mailbox list.                                                                                                                                                                      |
| Set Max Send/Receive Size                   | Sets the largest message the mailbox may send and receive, in MB.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                         |
| Set Send Quota                              | Sets the size at which the mailbox is stopped from sending.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                               |
| Set Send and Receive Quota                  | Sets the size at which the mailbox is stopped from sending and receiving.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                 |
| Set Quota Warning Level                     | Sets the size at which the user is warned that the mailbox is filling up.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                 |
| Set Calendar Processing                     | Configures how the resource handles booking requests, covering automatic processing and acceptance, conflict handling, meeting duration and booking window limits, what is stripped from the meeting item, and the response text sent back to organisers. Greyed out for anything other than a room or equipment mailbox.                                                                                                                                                                                                                                                                                 |

## Exchange Information

The card on the left summarises the mailbox. Its header carries a refresh button, and a warning appears above the details when Microsoft has blocked the mailbox for spam.

| Field                    | Description                                                                                                                                                                                                          |
| ------------------------ | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Mailbox Type             | The Exchange recipient type, such as `UserMailbox` or `SharedMailbox`.                                                                                                                                               |
| Hidden from GAL          | Whether the mailbox is hidden from the Global Address List.                                                                                                                                                          |
| Blocked For Spam         | Whether Microsoft has blocked the mailbox from sending because of spam activity.                                                                                                                                     |
| Focused Inbox            | Whether Focused Inbox is on for the mailbox.                                                                                                                                                                         |
| Retention Policy         | The retention policy applied to the mailbox.                                                                                                                                                                         |
| Mailbox Usage            | How much of the send and receive quota is in use, shown as a bar with the size used and the quota.                                                                                                                   |
| Forwarding Status        | Whether forwarding is off, or set to an internal or external address.                                                                                                                                                |
| Keep Copy in Mailbox     | Whether forwarded mail is also delivered to this mailbox. Shown only when forwarding is configured.                                                                                                                  |
| Forwarding Address       | The address mail is forwarded to. Shown only when forwarding is configured.                                                                                                                                          |
| Archive Mailbox Enabled  | Whether the archive mailbox exists.                                                                                                                                                                                  |
| Auto Expanding Archive   | Whether the archive can grow past its initial quota. The label reads **Auto Expanding Archive: (org)** when the setting comes from the organisation rather than the mailbox. Shown only when the archive is enabled. |
| Total Archive Item Size  | The size of the archive in GB. Shown only when the archive is enabled.                                                                                                                                               |
| Total Archive Item Count | The number of items in the archive. Shown only when the archive is enabled.                                                                                                                                          |
| Mailbox Holds            | Which holds apply to the mailbox: compliance tag, retention, litigation, in-place, eDiscovery and Purview retention holds, and whether the mailbox is excluded from an organisation-wide hold.                       |
| Mailbox Protocols        | Which access protocols are enabled: EWS, MAPI, OWA, IMAP, POP, ActiveSync and SMTP client authentication.                                                                                                            |

{% hint style="info" %}
The archive size and item count load from the report cache, which is refreshed once a day, and the card says how old they are. Use the card's refresh button to read them live from Exchange, for example to follow an archive move after **Start Managed Folder Assistant**. They stay live until you leave the page.
{% endhint %}

{% hint style="info" %}
The SMTP entry spells out its state rather than relying on the chip colour, because the underlying property records whether SMTP client authentication is _disabled_. A green **SMTP Disabled** chip is the secure outcome, **SMTP Enabled** is the one worth acting on, and **SMTP Unknown** means Exchange did not report the setting.
{% endhint %}

## Outlook Compose Settings

The card below **Exchange Information** shows how Outlook on the web and the new Outlook compose mail for this mailbox. Classic Outlook for Windows and Mac keeps its own settings and is not affected.

| Field                         | Description                                                                                     |
| ----------------------------- | ----------------------------------------------------------------------------------------------- |
| Undo send                     | How many seconds Outlook waits before sending, so the user can take a message back, or **Off**. |
| Always show From              | Whether the From field shows on every new message.                                              |
| Always show Bcc               | Whether the Bcc field shows on every new message.                                               |
| Forgotten attachment reminder | Whether Outlook warns when a message mentions an attachment but has none.                       |
| Default reply action          | Whether replying defaults to **Reply** or **Reply all**.                                        |
| Message format                | Whether new messages are HTML or plain text.                                                    |
| Read receipt requests         | Whether read receipts are sent automatically, never sent, or the user is asked each time.       |
| Link previews                 | Whether links in messages show a preview.                                                       |
| Default font                  | The font, size and colour new messages start with.                                              |

**Edit compose settings** opens a dialog with the current values filled in, including the default font, size and colour. Change what you need and confirm; the undo send delay goes up to 10 seconds, and 0 turns it off. The action is greyed out until the current settings have loaded. To set these for every mailbox in a tenant, use the **Set Outlook compose settings for all mailboxes** baseline standard.

## Regional Settings

The **Regional settings** card shows the mailbox language, time zone, working days and working hours. The working hours time zone is listed only when it differs from the mailbox time zone. The three actions on the card, **Set Mailbox Locale**, **Set Mailbox Time Zone** and **Set Working Hours**, change them; the card refreshes after each one.

## Proxy Addresses

Every address on the mailbox, listed with its type and whether it comes from Entra ID, Exchange or both. **Add Alias** opens a dialog where an address is built from a prefix and one of the tenant's domains, and several can be queued before submitting. Row actions promote an address to primary, or remove it.

{% hint style="info" %}
When an address appears in only one of Entra ID or Exchange, the card says so. This is usually a recent change that Microsoft is still propagating rather than a fault, so it is worth refreshing before acting on it.
{% endhint %}

## Mailbox Permissions

Who else can get into this mailbox, listed by user or group, access rights and the type of principal. **Add Permissions** opens a dialog offering Full Access, with an automapping switch so Outlook adds the mailbox on its own, along with Send As and Send on Behalf. A toggle in the dialog widens the picker to include mail-enabled security groups. The row action removes a permission.

## Mailbox Access

The other mailboxes this user can get into, listed with the mailbox name, its address and the rights held. The row action removes the user's access to the selected mailbox.

{% hint style="info" %}
This card is built from the cached mailbox permission report rather than a live Exchange query, which is what makes it fast enough to show a whole tenant's delegations. It only reflects what was true at the last cache sync, and reports an error asking you to sync the cache when no report data exists yet.
{% endhint %}

## Calendar Permissions

Who has access to this mailbox's calendar folders, listed by user or group, access rights, folder name and principal type. Grants to people outside the organisation show as `External` or `External (published link)`, together with the address the calendar was shared with. To share the calendar with someone outside the organisation, add them to the tenant as a guest first, then pick them under **Guests (external sharing)** in the dialog. Guests can be given Reviewer, Limited Details or Availability Only, and the tenant's sharing policy must allow external calendar sharing. **Add Permissions** opens a dialog offering the full set of Exchange folder levels: Owner, Publishing Editor, Editor, Publishing Author, Author, Non Editing Author, Reviewer, Contributor, Limited Details, Availability Only and None. A **Delegate with Private item access** switch is available with Editor, which turns the grant into delegate access and lets the delegate see items marked private. The row action removes a permission.

## Contact Permissions

The same arrangement applied to the mailbox's contact folders, with the same permission levels and the same row action.

## Current Mailbox Rules

The inbox rules on the mailbox, listed with whether each is enabled, its name, description and priority. Row actions enable, disable or delete a rule.

{% hint style="info" %}
This card is worth a look during a compromise investigation, since rules that move or forward mail are a common way for an intruder to hide their activity. The bec.md tab gathers this alongside the other indicators.
{% endhint %}

## Mobile Devices

Lists the phones and tablets that connect to this mailbox through Exchange ActiveSync or Outlook for iOS and Android, with each device's model, operating system, access state and the last time it synced. Open a device to see its full details, including when a wipe was requested and when the device confirmed it.

| Action            | Description                                                                                                                                                                                                                              |
| ----------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Allow Device      | Adds the device to the mailbox's allowed list, so it may sync even when the tenant quarantines or blocks new devices.                                                                                                                    |
| Block Device      | Adds the device to the mailbox's blocked list.                                                                                                                                                                                           |
| Account-only Wipe | Removes this account's email, calendar and contacts from the device and leaves everything else on it alone. The wipe runs the next time the device connects. Exchange refuses it for older mail apps that do not support account-only wipe. |
| Cancel Wipe       | Withdraws a wipe the device has not yet carried out. Available only while a wipe is pending.                                                                                                                                                 |
| Delete Device     | Removes the device partnership from the mailbox. The device can register again the next time it connects, unless it is blocked.                                                                                                          |

## Trusted and Blocked Senders/Domains

The user's own safe and blocked sender lists, listed by type and value. **Remove Entry** takes an entry off its list. Select several entries to remove them all at once, and the list refreshes when the removal finishes.

## Mailbox Forwarding

Sets where the mailbox's mail goes.

| Field                                                   | Description                                                                                                                                |
| ------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------ |
| Forward to Internal Address                             | Forwards to another recipient in the tenant, chosen from users and contacts.                                                               |
| Forward to External Address                             | Forwards to an address outside the tenant. The tenant's remote domain settings have to allow automatic forwarding for this to take effect. |
| Disable Email Forwarding                                | Clears the forwarding configuration.                                                                                                       |
| Keep a Copy of the Forwarded Mail in the Source Mailbox | Delivers the message to this mailbox as well as forwarding it. Without this, forwarded mail leaves no copy behind.                         |

## Out Of Office

Sets the mailbox's automatic replies.

| Field                                                    | Description                                                                                                                        |
| -------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------- |
| Auto Reply State                                         | Enabled, Disabled, or Scheduled for a fixed period.                                                                                |
| Start Date/Time, End Date/Time                           | The period replies are sent for. Only used when the state is Scheduled.                                                            |
| Internal Message                                         | The reply sent to people inside the organisation.                                                                                  |
| External Message                                         | The reply sent to people outside the organisation.                                                                                 |
| Block my calendar for this period                        | Creates a calendar event covering the absence, with a subject of your choosing. Only offered for a scheduled reply.                |
| Automatically decline new invitations during this period | Declines invitations that arrive for the absence. Only offered for a scheduled reply.                                              |
| Decline and cancel my meetings during this period        | Declines and cancels meetings already in the calendar, with an optional message to organisers. Only offered for a scheduled reply. |

## Recipient Limits

Sets the largest number of recipients the mailbox may address in a single message, which is a practical brake on a compromised account being used to send in bulk.

## Custom Attributes

Edits the mailbox's Custom Attributes 1–15. These are Exchange mailbox fields, not the directory attributes on Edit User, and not CIPP Custom Data.

Attributes that already have a value show as rows. Use **Add attribute** to set others. Leave a value blank and submit to clear that attribute; attributes you do not list are left alone.

If the mailbox is synced from on-premises and Exchange attributes are still managed there, CIPP shows the current values but does not allow editing. Cloud-only mailboxes can always be edited. For synced mailboxes, editing becomes available once Exchange cloud management is turned on for that mailbox (for example with the Enable Exchange Cloud Management standard).

The same editor is available from **Actions → Set Custom Attributes**, and as a bulk action under Email → Administration → Mailboxes.

{% include "../../../../../../.gitbook/includes/feature-request.md" %}
