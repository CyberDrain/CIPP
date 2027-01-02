---
description: Build a baseline, assign it to tenants and stage its rollout
---

# Add or Edit Baseline

The editor is where a baseline is given its name, its tenants, and the standards it applies. Standards are organised into stages, and a tenant receives a stage's standards only once it has met that stage's graduation conditions, which lets a baseline roll out gradually rather than all at once.

Leaving the page with unsaved work prompts you to confirm first.

## Overview

{% @storylane/embed subdomain="app" linkValue="av1rymxqugob" url="https://app.storylane.io/share/av1rymxqugob" %}

## Page Actions

| Button            | Description                                                                                                                                                                                                                                                                                                                     |
| ----------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Back to Baselines | Returns to [Manage Baselines](templates.md), even when the editor was opened from the Alignment page.                                                                                                                                                                                                                           |
| Save Baseline     | Saves the baseline once you confirm. Greyed out until the three items in **Setup Progress** are complete. After a save you are offered a check of the assigned tenants, which makes no changes and reports its results on the [Alignment](alignment.md) page. Otherwise the schedule picks the baseline up within twelve hours. |
| Add Stage         | Adds a stage, either empty or as a copy of the stage currently open, including its standards and graduation conditions. A baseline holds at most 20 stages; once it has 20 the button is greyed out and reads **Maximum of 20 stages reached**.                                                                                 |

## GitHub Sync

A baseline imported from a GitHub repository, or saved to one, shows a chip under the page title naming that repository. It reads **Synced from** the repository while the baseline matches the copy there, and **Modified since last push to** the repository once it holds changes the repository does not. Selecting the chip opens the baseline's file on GitHub. A copy opened with **Clone & Edit Baseline** carries no chip.

Saving a synced baseline adds these fields to the confirmation.

| Field          | Description                                                                                                                |
| -------------- | -------------------------------------------------------------------------------------------------------------------------- |
| Save to GitHub | Pushes the baseline to the repository it came from as part of the save. Offered only when you can push to that repository. |
| Commit Message | The commit message for the push. Appears once **Save to GitHub** is on, and is then required.                              |

Saving without pushing keeps your changes in CIPP only, and the repository copy stays out of date until you push it. Where you cannot push to the repository, the next sync replaces your changes if the file changes upstream. To keep a copy that upstream never touches, use **Clone & Edit Baseline** on the [Manage Baselines](templates.md) page.

Importing the baseline again from its repository, for example to take an upstream change, updates it in place. Its stages and standards come from the repository copy, while its **Assigned Tenants**, **Excluded Tenants**, alerting settings, and **Disable Scheduled Runs** stay as they are. If the repository file names tenants of its own, those replace **Assigned Tenants**.

## Baseline Details

| Field                  | Description                                                                                                                                           |
| ---------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------- |
| Baseline Name          | The name the baseline is listed under. Required.                                                                                                      |
| Description            | Free text describing what the baseline is for.                                                                                                        |
| Assigned Tenants       | The tenants and tenant groups the baseline applies to. Required before the baseline can be saved.                                                     |
| Excluded Tenants       | Tenants and tenant groups that are left out even though a group or All Tenants assignment would otherwise include them. An excluded group leaves out every tenant in it. |
| Disable Scheduled Runs | Stops the baseline running on its schedule. It then runs only when you run it yourself, and deviations are neither detected nor corrected in between. |

When a tenant is onboarded with the option to exclude it from All Tenants standards, it is placed in the **Excluded onboarded tenants** tenant group, and that group is added to **Excluded Tenants** on every baseline assigned to All Tenants. The group is managed by onboarding, so it cannot be edited or deleted from the tenant groups page. To bring a tenant back under your All Tenants baselines, remove it from the group on its [edit.md](../manage/edit.md "mention") page.

## Alerting

| Field                                          | Description                                                                                                                            |
| ---------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------- |
| Custom alert email addresses (comma separated) | Sends this baseline's alerts to these addresses instead of the global notification settings.                                           |
| Custom webhook URL                             | Sends this baseline's alerts to this webhook instead of the global notification settings.                                              |
| Disable Alerts for this baseline               | Stops all email, webhook, and PSA notifications for the baseline. Deviations are still detected and still shown on the Alignment page. |

Leave the address and webhook fields empty to deliver through the global CIPP notification settings. Which events raise an alert at all is set per standard, in the standard's own settings.

## Setup Progress

A checklist of the three things a baseline needs before it can be saved: a name, at least one tenant or tenant group, and at least one standard in any stage.

## Baseline Summary

| Field                       | Description                                                                              |
| --------------------------- | ---------------------------------------------------------------------------------------- |
| Stages                      | How many stages the baseline currently has.                                              |
| Standards across all stages | How many distinct standards it applies in total.                                         |
| Potential Secure Score gain | The Secure Score increase available if every standard in the baseline becomes compliant. |
| Last updated                | When the baseline was last saved, and by whom.                                           |

## Stages

Each stage has its own tab. Stage 1 always applies to every assigned tenant, so it carries no conditions. Every stage after it has graduation conditions deciding when a tenant moves up. Earlier stages keep applying, and where the same standard appears in two stages the later stage's settings win.

A chip next to the stage name shows how many tenants are currently sitting in that stage.

Stages after Stage 1 can be reordered with the up and down arrows beside the stage name. A stage keeps its name, standards and graduation conditions when it moves, and the stage numbers are renumbered to match. Stage 1 never moves and nothing can be moved above it, so the up arrow is greyed out on Stage 2 and the down arrow on the last stage.

Saving never moves a tenant forward. Where stages have been removed, reordered or inserted, each tenant keeps only the leading stages it had already reached, and is moved back where the stage it sat in has changed. The move is recorded on the [Alignment](alignment.md) page's Historic View.

### Graduation Conditions

Add as many conditions as you need. With more than one, a **Condition Logic** field appears and sets whether all of them must match or any one of them is enough. A stage with no conditions can only be advanced into by hand, from the Alignment page.

**Add OR Condition Group** adds another set of conditions, with its own Condition Logic. A tenant advances once it meets any one group. For example, one group can require that the tenant is in a tenant group and that all previous stage items applied successfully, while a second group holds only manual approval, so an operator can still move a tenant forward that does not meet the first group. A tenant outside a required tenant group is only held back when every group requires a tenant group it is not in, or excludes one it is in.

| Condition                                     | Description                                                                                                                        |
| --------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------- |
| Time in previous stage                        | The tenant has spent a given number of days or weeks in the stage before this one.                                                 |
| Tenant variable                               | A custom variable on the tenant matches the value you give, compared with equals, not equals, starts with, or does not start with. |
| Is in tenant group                            | The tenant belongs to the tenant group you choose. Where all conditions must match, a tenant outside the group never reaches this stage, so its rollout ends at the stage before. |
| Is not in tenant group                        | The tenant does not belong to the tenant group you choose, for example a group of tenants that opted out of a policy. Where all conditions must match, a tenant in the group never reaches this stage and cannot be moved into it by hand. Add a tenant to the group before it reaches the stage: a tenant that has already advanced stays there. Check that the group lists its members before you use it: a new dynamic group is empty until its rules have run. If the group is deleted, this condition is never met, so where all conditions must match no tenant advances until you pick another group. |
| All previous stage items applied successfully | Every standard from the earlier stages is compliant or accepted for the tenant. A standard the tenant is not licensed for does not hold the tenant back. |
| All previous stage items applied successfully (skip report only) | The same, but standards set to report only are left out, so a standard you only report on in an early stage does not hold the tenant back. If every earlier standard is report only, the condition is met. |
| Manual approval by an operator                | The tenant waits until an operator advances it from the [Alignment](alignment.md) page.                                            |

### Standards In This Stage

**Add Standards** opens the catalogue, where standards can be searched by name, description, or benchmark tag, and narrowed by category, impact, the source that recommends them, and compliance tags. The results can be sorted, and shown as cards or as a list.

Each standard added to the stage expands to show its own settings, along with its impact, the Secure Score points it is worth, the benchmarks that recommend it, and the licences a tenant needs before it counts towards scoring. On the **Requires** chip, licences joined by **or** are alternatives, and groups joined by **and** are all needed. A setting marked **Enforced by the standard definition and cannot be changed** is greyed out and shows the value the standard always applies. Standards that support it can be added more than once, so the same standard can be configured differently within one stage. Those standards carry a plus button on their row, with the tooltip **Add another** followed by the standard's name, which adds a further copy to the stage and opens it straight away so you can set it up.

A retired standard no longer appears in the catalogue. When a baseline still holds one, a warning above the stages lists each retired standard with its stage and the standard that replaces it. **Add to Stage** adds the replacement to that stage so you can set it up; then remove the retired standard and save the baseline. A retired standard keeps running until you remove it.

Above a stage's standards, the search box narrows them by name, description, category or tag, and the **All**, **Auto-remediate** and **Report only** buttons show only the standards with that setting, each with a count.

A switch or number in a standard's settings can take a custom variable instead of a fixed value, so tenants can differ. Select **Use a custom variable** beside the setting and pick a variable of the Boolean type for a switch, or the Number type for a number: each tenant then uses its own value, or the value set for all tenants. Only variables of the matching type are listed, and **Use a fixed value** switches back. If a tenant's value is missing, isn't a number, or falls outside the number's allowed range, that standard is skipped for the tenant and reported as not configured. See [global-variables.md](../administration/tenants/global-variables.md "mention").

The swap button on a standard's row moves it to another stage of this baseline, keeping its settings. A stage that already holds the same standard is greyed out. The same menu has a **Copy to** entry for each other stage, which adds a copy there and leaves the original in place. A standard that can be added more than once is copied as a new, separate instance; a standard that can only be added once is copied only to a stage that doesn't already hold it, and where it sits in two stages the later stage's settings win. The same menu offers **Move to another baseline...** and **Copy to another baseline...**, and the swap button beside a stage's name offers **Move stage to another baseline...** and **Copy stage to another baseline...**. Pick the other baseline, then where the settings go. A single standard can go into one of that baseline's stages, or into a new stage of its own at the end, named after the standard and this baseline. A standard that can only be added once can't go into a stage that already has it. A whole stage always becomes a new stage, at the end unless you choose a stage to place it after, and keeps its name and graduation conditions. A new stage without graduation conditions, such as a single standard's own stage or a copy of Stage 1, always goes at the end, and no tenant moves into it until you add a condition, and the other baseline can't be saved in the editor until you do. Tenants already in that baseline's later stages stay where they are. Tenants assigned to the other baseline get these settings on its next run. A move also removes them from this baseline, while a copy leaves this baseline unchanged. Moving Stage 1 empties it rather than removing it. These options appear once the baseline is saved and another baseline exists, and are greyed out while this baseline has unsaved changes.

Three settings are common to every standard.

| Setting                                        | Description                                                                                                                                                                                                                                                 |
| ---------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Automatically fix this when the setting drifts | Corrects the setting back to its expected value on every run. Left off, the deviation is only reported.                                                                                                                                                     |
| Alert on new deviation                         | Raises an alert when the setting starts to deviate. No further alert is sent while it stays in **Drift**, however often the check runs. You are alerted again only after the setting is compliant or the deviation is accepted, and it then deviates again. |
| Alert when remediated                          | Raises an alert when automatic fixing corrects a setting that was not compliant. A setting that is reapplied on every run while already compliant raises no further alert.                                                                                                                                                                                             |

**Set all standards to** switches one of those settings on or off across every standard in the stage at once.

| Option                                | Effect on every standard in the stage   |
| ------------------------------------- | --------------------------------------- |
| Report only (no auto-remediation)     | Turns automatic fixing off.             |
| Automatically fix when settings drift | Turns automatic fixing on.              |
| Alert on new deviation                | Turns **Alert on new deviation** on.    |
| No alert on new deviation             | Turns **Alert on new deviation** off.   |
| Alert when remediated                 | Turns **Alert when remediated** on.     |
| No alert when remediated              | Turns **Alert when remediated** off.    |

**Detect Intune Drift** and **Detect Conditional Access Drift** work differently from other standards. Instead of checking one setting, they raise a deviation for every Intune or Conditional Access policy in the tenant that no baseline template covers. They never change anything automatically, even with automatic fixing turned on. Review each policy on the [Alignment](alignment.md) page, where denying it removes the policy on the next run. Temporary travel policies created by Vacation Mode are not reported.

**Detect Conditional Access Drift** can also leave out policies by name, for example ones a security vendor manages. Enter text under **Ignore policies whose name starts with**, **Ignore policies whose name contains**, or **Ignore policies whose name ends with**, such as `[HUNTRESS]`. Each takes several entries, matching ignores upper and lower case, and a policy matching any entry is never reported.

{% hint style="warning" %}
Each of these standards has a single result per tenant, however many policies it finds. You are alerted when the first uncovered policy appears. Any policy added or changed after that raises no alert of its own while the earlier ones are still awaiting a decision. To be alerted about new policies, accept every existing uncovered policy on the [Alignment](alignment.md) page, or add a template to the baseline that covers it, so the standard is back to compliant.
{% endhint %}

**Limit accounts in an admin role** raises a deviation when more accounts hold an Entra admin role than **Maximum number of accounts** allows. Add it once per role, each with its own maximum, for example two for Global Administrator. Users count whether they hold the role right now or are PIM eligible for it, and the members of a group holding the role count one by one, including users who are PIM eligible for the group. If CIPP does not know who is in the group, the group counts as one. **Count apps (service principals) that hold the role** is on by default. Partner access through GDAP is not counted.

Above the maximum, every account holding the role is listed on the [Alignment](alignment.md) page. Open the deviation and use **Accept this property only** on each account you know, and an account that gets the role later shows as new drift. **Accept Deviation** accepts the standard as a whole, including accounts added later. The standard only reports: it never removes a role from anyone.

**Defender Antivirus Policy**, **Defender Attack Surface Reduction Rules**, **Defender EDR Configuration** and **Defender AV Exclusion Policy** each manage one Intune policy with a fixed name. When **Policy Assignment** is set to anything other than **Do not assign**, the policy must be assigned to exactly that target and the excluded groups you name, so any other group, exclusion or assignment filter added by hand shows as drift and automatic fixing removes it. With **Do not assign**, or with the field left empty, the assignment is yours to manage and is neither checked nor changed. Automatic fixing updates an existing policy instead of replacing it, so the policy keeps its ID and assignments. When only the assignment is wrong, the settings are left as they are. When a setting is wrong, it writes the settings the standard configures, so other settings added to the policy by hand are removed, apart from per-rule exclusions on attack surface rules that stay on, and the policy's **Attack Surface Reduction Only Exclusions** list.

**Custom group** assigns the policy to the groups you name, and **Excluded group(s)** leaves groups out. Names must match exactly. CIPP reads them from its synced groups, so a new group is found after the next sync or after **Sync Groups Report**. Where a group is missing, matches more than one group, is both chosen and excluded, or the synced groups are more than 48 hours old, the standard changes nothing on that tenant and says why. Each of these standards keeps one policy per tenant, so servers and workstations share its settings. For different server settings, exclude the server group here and deploy a second policy, with its own policy name, through an Intune Template standard.

For attack surface reduction, a rule set to off counts as not enabled. Every enabled rule must be in the chosen mode, and the [Alignment](alignment.md) page names the rules that are in another mode. To run different rules in different modes, use the Intune Template standard instead.

**Defender Antivirus Policy** can also set unwanted app protection, the scheduled scan's type, day and time, a daily quick scan, file hash computation and whether local administrators can see exclusions. Each of these starts blank. A blank one is not checked or written, so a value added to the policy by hand for it is removed when automatic fixing rewrites the policy: choose the value here to keep it. Clearing a choice changes nothing on the policy until then, so pick **Off** or **Never** to turn something off. Times are the device's local time.

| Setting | Microsoft's guidance for Defender for Business |
| --- | --- |
| Potentially unwanted app (PUA) protection | Block. Windows 11 22H2 and later devices onboarded to Defender only audit by default. |
| Scheduled Scan Type | Quick scan |
| Scheduled Scan Day and Time | A weekly scan, on a day and time you choose |
| Daily Quick Scan Time | 2:00 AM is the listed default |

The recommendations come from Microsoft's [next-generation protection](https://learn.microsoft.com/en-us/defender-business/mdb-next-generation-protection) page. Pick a time when devices are usually on: with this standard's default settings a missed scheduled scan is not run later. File hash computation makes [file indicators](../../security/defender/indicators.md) reliable, and can slow a device that copies large files, such as from a network share over VPN.

**Default Anti-Phishing Policy**, **Default Malware Filter Policy**, **Default Safe Attachment Policy**, **Default SafeLinks Policy**, and **Default Spam Filter Policy** apply their policy to every accepted domain in the tenant. A user or group added to the policy's rule narrows it to those recipients only, so it is reported as a deviation, and automatic fixing removes it.

With automatic fixing on, **Default Spam Filter Policy** and **Default Anti-Phishing Policy** switch their policy's rule back on when it has been disabled, so the policy applies again.

**Rule priority** on these two standards sets where the policy's rule sits among the tenant's other anti-spam or anti-phishing rules. When several rules cover a user, only the highest one applies to them. Microsoft's Standard and Strict preset security policies always apply before any custom rule, whatever this setting says.

| Option                                 | Effect                                                                                                                                                                                                                                               |
| -------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Highest (above all other custom rules) | The default. The rule is kept above every other custom rule, so it applies to everyone it covers.                                                                                                                                                    |
| Lowest (below all other custom rules)  | The rule is kept below every other custom rule, so a rule made for particular users or groups, with its own exceptions, applies to them instead. A rule later added below it shows as drift, and automatic fixing moves the rule back to the bottom. |
| Leave the priority as it is            | The rule's position is not checked or changed, so you can place it by hand in the Microsoft Defender portal.                                                                                                                                         |

The setting has no effect when **Default Spam Filter Policy** manages the tenant's built-in default anti-spam policy, which has no rule.

**Defender Indicator Template** keeps the files, certificates, IP addresses, URLs or domains of a [Defender indicator template](../../security/defender/indicator-templates.md) allowed or blocked. It removes only indicators that template added, never changes one added by hand, and reports a value that already has another action as a conflict.

**Define Global Calling Policy for Teams** sets recording, transcription, Copilot, forwarding to external numbers, spam filtering, busy on busy and voicemail for one-to-one and phone calls. It and **Set Teams meeting Copilot and recording defaults** can also turn on **Require participant agreement for recording and transcription**, which mutes the other participants when recording or transcription starts until they agree to be included. A caller on a phone line is treated as having agreed and is not asked. Every setting in both standards starts blank, which leaves the tenant's current value alone and is not checked for drift.
**Guest calling in Teams**, **Guest meeting settings in Teams** and **Guest messaging settings in Teams** control what guest users can do in Teams. Guest calling is a single switch that starts off, so guests cannot make private calls to your users. In the meeting and messaging standards every setting starts on **Don't change**, which leaves the tenant's current value alone and is not checked for drift, except three that are preselected: guests starting Meet now meetings is off, guest screen sharing is limited to a single application, and guests deleting bot messages is off. Set any of them back to **Don't change** to leave it as the tenant has it.

**Shared and private channel settings for Teams**, **Block anonymous users from joining Teams meetings**, **End-to-end encryption for Teams calls and meetings**, **Voicemail transcription and data sharing for Teams** and **Teams resource account content access and scoped people search** each preselect a value for the settings they are named for and leave the rest on **Don't change**. **Block anonymous users from joining Teams meetings** applies to every meeting in the tenant, whatever the meeting policies allow. The options added to **Global Messaging Policy for Microsoft Teams**, **Define Global Meeting Policy for Teams**, **Define Global Calling Policy for Teams** and **Disallow emails to be sent to channel email addresses** all start on **Don't change**, so baselines saved before they were added keep behaving as they did.

**Sign out inactive users from SharePoint and OneDrive** sets the SharePoint admin center's idle session sign-out. **Enable Activity based Timeout** sets the Microsoft 365-wide idle session timeout, which covers Outlook on the web, Office for the web, SharePoint and the admin portals. When the Microsoft 365-wide timeout is on, Microsoft uses it instead of the SharePoint setting.

**Defender Custom Detection Template** keeps the rule of a [custom detection template](../../security/defender/detection-rule-templates.md) in place in Microsoft Defender XDR: it creates the rule when it is missing and puts it back when it was edited or switched off. It reports another rule with the same name or alert title as a conflict, and never changes a rule it did not create.

**Turn on co-authoring for files with sensitivity labels** changes how Office stores label information in files. Microsoft advises against turning it off again, so check that every Office client is on a supported version first.

**Keep audit log records for a set period** creates or updates one audit log retention policy covering every record type. Each audit log retention policy in a tenant needs its own priority, so the change fails if another policy already uses the one you choose. Records are only kept longer than one year for users with the 10-Year Audit Log Retention add-on.

**Turn off POP and IMAP for all mailboxes** turns both protocols off on every existing mailbox and on every mailbox plan, so new mailboxes start with them off. Add service accounts or apps that still read mail over POP or IMAP under **Excluded mailboxes**, by their primary email address; they are not checked or changed.

**Defender Web Content Filtering** blocks the chosen website categories through one Defender web content filtering policy named **CIPP Web Content Filtering**, and records visits to every other category. It is compliant when every chosen category is blocked by a policy that covers all devices, whoever made it, so a policy made by hand that already blocks them is left as it is and nothing is added beside it. Defender for Business allows one policy per tenant: there, another policy that is in the way shows as an error on the [Alignment](alignment.md) page and nothing is changed. Block the categories in that policy, or remove it on the [Defender Web Content Filtering](../../security/defender/web-content-filtering.md) page. CIPP never changes or deletes a policy under another name. Where its own policy cannot be changed in place, CIPP removes it and creates it again.

In **Configure Outlook on the web features** and **Set reply-all storm protection and block legacy TLS clients**, every setting can be left on **Do not change** or blank, which leaves the tenant's current value alone and is not checked for drift. The Outlook on the web settings apply to the tenant's default Outlook on the web mailbox policy.

**Honor DMARC policy** and the two DMARC actions in **Default Anti-Phishing Policy** work with or without Defender for Office 365. They start on **Leave the tenant's setting**, which is not checked or changed. Microsoft recommends **On**, **Quarantine the message** for a sender whose DMARC policy is quarantine, and **Reject the message** for a sender whose policy is reject. If a client's mail passes through another filtering service before Microsoft 365, Microsoft applies the sender's DMARC policy only when Enhanced Filtering for Connectors is on for that service, and a service that changes messages can make genuine mail fail DMARC. See Microsoft's [spoof protection and sender DMARC policies](https://learn.microsoft.com/defender-office-365/anti-phishing-policies-about#spoof-protection-and-sender-dmarc-policies).

**Default Anti-Phishing Policy** also manages who Defender for Office 365 protects from impersonation, on tenants licensed for it. Tenants without that licence ignore these settings. The standard enables mailbox intelligence, so user impersonation protection applies when the sender and recipient are emailing for the first time.

| Setting                             | Description                                                                                                                                                                                                                                                                                                                                                                     |
| ----------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Users to protect from impersonation | **Keep the tenant's current list**, the default, leaves the policy's list as it is. **All licensed users** protects every enabled, licensed member with a user mailbox, plus the entries in **Users to protect**. External addresses already in the policy, for example outside counsel added in the Defender portal, are kept; internal addresses of people who no longer qualify are removed. **Only the users listed** makes the policy's list exactly **Users to protect**. |
| Users to protect                    | Used with **All licensed users** or **Only the users listed**. Enter `Display Name;address`, for example `CEO;ceo@contoso.com`. Entries with the same address and different names are supported. A bare address uses the mailbox's display name when available. A tenant list or collection variable such as `%keypeople%` expands to its entries for each tenant. |
| Custom domains to protect           | Partner or supplier domains, for example `fabrikam.com`. Leave it blank to leave the policy's list as it is. The tenant's own domains are always protected.                                                                                                                                                                                                                       |

Exchange allows 350 protected user entries and 50 custom domains per policy. CIPP stops the standard with an error on the [Alignment](alignment.md) page if a list it manages exceeds its limit or contains an invalid entry or unresolved tenant variable. Under **All licensed users**, if the combined list would exceed 350 entries or either directory cache is more than 48 hours old, CIPP logs a warning and skips the user list update. It still checks and fixes the rest of the policy. The directory caches normally refresh nightly. To empty either list, choose **Keep the tenant's current list** or clear **Custom domains to protect**, then clear the list in the Defender portal.

{% hint style="warning" %}
With automatic fixing on, **All licensed users** adds eligible user mailboxes and configured entries to the protected user list. It removes other internal entries, including ones added by hand. Before choosing it, check tenants where internal users were added to the list by hand, and use **Only the users listed** or **Keep the tenant's current list** for them. Impersonation detections use the actions set in this standard for every protected user and domain. The default actions quarantine the message. **Delete** removes it.
{% endhint %}

**Set the state of the built-in Report button in Outlook** can also decide where Teams messages and calls that users report go. Under **Let users report messages and calls in Teams**, choose **On, sent to the same place as reported mail** to follow the report button settings: Microsoft only without a destination address, and Microsoft and the reporting mailbox, or the mailbox only, with one. While the button is **Disabled**, for example because another product's button is used, Teams is left as it is. Microsoft offers this on tenants with Defender for Office 365 outside US government clouds, so other tenants skip it. Whether users see the report option is set in the Teams admin center: in the messaging policy for messages and in the calling settings for calls. See Microsoft's [user reported settings in Teams](https://learn.microsoft.com/defender-office-365/submissions-teams).

{% hint style="info" %}
Standards arrive with automatic fixing switched off. Nothing is changed in a tenant until you turn it on, either per standard or with **Set all standards to**.
{% endhint %}

{% include "../../../../.gitbook/includes/feature-request.md" %}
