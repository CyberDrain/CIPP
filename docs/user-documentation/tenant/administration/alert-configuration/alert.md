---
description: Manage scheduled tenant alerts.
---

# Add Alert

CIPP offers a set of alert checks that run against your tenants and notify you through your configured channels. Some duplicate Microsoft Alerts functionality in a more MSP-friendly manner, and some are not available as a Microsoft Alert at all. Similar to standards, you choose the alert type, select one or more tenants or tenant groups, configure the criteria, then decide how you want to be notified.

{% hint style="info" %}
This same page is used for the Edit Alert and Clone & Edit Alert actions, with the selected alert's configuration loaded in for you to review, alter and save.
{% endhint %}

## Alert Types

Within CIPP, there are two types of alerts. Choose one of the two cards at the top of the page to reveal the matching form.

* **Audit Log Alert** - Creates an alert based on a received Microsoft audit log entry.
* **Scripted CIPP Alert** - Creates an alert based on data processed by CIPP, pulling from sources other than the audit logs.

## Alert Timing

* **Audit Log Alerts** - A delay of up to 15 minutes is normal. See [How Audit Log Alerts Work](audit-log-alerts-explained.md).
* **Scripted CIPP Alerts** - Each alert comes with a default recurrence suggested by the CIPP team, which you can adjust as needed. The available recurrences are every 30 minutes, hour, 4 hours, 6 hours, day, 7 days, 14 days, 21 days, 30 days or 365 days. Alerts whose data only refreshes on a schedule, such as daily, set a minimum run interval, and only recurrences at or above that minimum are offered for them.

## Tenant Selector

Both alert types share the same tenant scoping card.

| Field                      | Description                                                                                         |
| -------------------------- | --------------------------------------------------------------------------------------------------- |
| Included Tenants for alert | The tenants, tenant groups or \*All Tenants the alert applies to. At least one entry is required.   |
| Excluded Tenants for alert | Optional. Tenants selected here are skipped even if they fall within the included tenants or group. |

{% hint style="info" %}
Tenant group membership is resolved each time the alert runs, for both alert types. A tenant added to or removed from a targeted group is picked up automatically, with no need to edit and re-save the alert.
{% endhint %}

## Alert Criteria

The criteria card changes depending on which alert type you selected.

### Audit Log Alert

| Field                                         | Description                                                                                                                                                               |
| --------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Select an alert preset, or customize your own | Loads a ready-made set of conditions for a common scenario. Once loaded, the conditions can still be edited, or you can skip the preset and build the alert from scratch. |
| Select the log source                         | The audit log the alert watches, either Azure AD or Exchange. This determines which properties are offered in the condition builder. Required.                            |

Use **Add a condition** to build the rule. Each condition is a property, an operator and an input value, and multiple conditions are combined, so the alert only triggers when all of them match. The delete icon at the end of a row removes that condition.

| Field           | Description                                                                                                                                                                                  |
| --------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Select property | The audit log property to test. The list is driven by the chosen log source. You can also type a property that is not in the list to create a custom one, which is treated as a text value.  |
| is              | The comparison to apply: `Equals to`, `Not Equals to`, `Like`, `Not like`, `Does not match`, `Greater than`, `Less than`, `In`, or `Not In`. `Like` and `Not like` accept wildcards: `*` matches any run of characters and `?` matches a single character, so `UserId` `Not like` `*@contoso.com` leaves out every user in that domain. Without a wildcard they only match the exact value. `Does not match` takes a regular expression. |
| Input           | The value to compare against. This is a free-text box for most properties, a picker when the property has a known set of values, and a multi-value picker when the operator is In or Not In. A condition with an operator but no value cannot be saved: pick at least one value or remove the condition. |

#### Using variables in conditions

The Input accepts custom variables and tenant variables such as `%defaultdomain%`, resolved separately for each tenant the alert covers, so one alert can match different values per tenant. Type `%` to pick from the list. A list variable is meant for `In` or `Not In`: `UserId` `In` `%breakglassaccounts%` matches any of that tenant's accounts. A tenant without the variable keeps the typed text, so that condition matches nothing there. Variables do not work in the Operation property.

#### Alerting on failed sign-ins

With the Azure AD log source, a failed sign-in (operation `UserLoginFailed`) carries two properties that say why it failed:

| Property      | Contains                                                        | Example                      |
| ------------- | --------------------------------------------------------------- | ---------------------------- |
| `ErrorNumber` | The AADSTS error code as a number, without the `AADSTS` prefix. | `53003`                      |
| `LogonError`  | The name of the same error.                                     | `BlockedByConditionalAccess` |

Both properties offer a picker of the error codes and names Microsoft publishes, so you can search for the error you want rather than typing it. For example, to alert when Conditional Access blocks a sign-in, use either `ErrorNumber` `Equals to` `53003` or `LogonError` `Equals to` `BlockedByConditionalAccess`.

For what each code means, see Microsoft's [AADSTS error code reference](https://learn.microsoft.com/en-us/entra/identity-platform/reference-error-codes). The full list of sign-in record properties is in Microsoft's [Azure Active Directory STS logon schema](https://learn.microsoft.com/en-us/office/office-365-management-api/office-365-management-activity-api-schema#azure-active-directory-secure-token-service-sts-logon-schema).

#### Alerting on changes to a specific user

In Azure AD records, `UserKey` and `CIPPUserKey` name whoever made the change, not the account it was made to. To alert when something happens to a particular account, such as a break glass account being deleted or removed from a role, use `CIPPTargetUser`. It holds the UPN of the user the change was made to, including for deleted users. Use `CIPPTargetUser` `In` with one or more UPNs, for example `CIPPTargetUser` `In` `breakglass@contoso.com`.

The presets that start with **A specific user** (added to or removed from a role, deleted, sessions revoked, MFA disabled, password reset, Temporary Access Pass created) include this condition. Enter the accounts to watch before saving.

#### Leaving out Microsoft apps

When a service principal is created, the record says which tenant owns the app. CIPP sets `CIPPMicrosoftApp` to `true` when that owner is Microsoft, so `CIPPMicrosoftApp` `Not Equals to` `true` leaves out the Microsoft apps that tenants add on their own as services are enabled. The **A service principal has been created** preset includes this condition, and `ResultStatus` `Not Equals to` `Failure` so attempts that failed and created nothing are left out too. Alerts created from the preset before these were added need the conditions added by hand.

### Scripted CIPP Alert

| Field                            | Description                                                                                                            |
| -------------------------------- | ---------------------------------------------------------------------------------------------------------------------- |
| What alerting script should run  | The CIPP alert check to run. See [#available-alerts](alert.md#available-alerts "mention") for the full list. Required. |
| When should the alert run        | How often the check repeats. Required. Recurrences shorter than the alert's minimum run interval are not offered.      |
| When should the first alert run? | The date and time of the first run, with the recurrence counted from there.                                            |

{% hint style="info" %}
Opening an existing alert that was saved with a recurrence shorter than its minimum run interval raises the recurrence to the minimum, and saving the alert keeps the new value. Until it is saved, the alert keeps its old schedule, but runs that fall inside the minimum interval since the last completed run for that tenant are skipped. Skipped runs are listed on [run-history.md](run-history.md "mention").
{% endhint %}

Some alert scripts need extra information, such as a threshold value or a list of items to watch. Any additional fields appear beneath the recurrence options once you have selected the script and are labelled by the script itself.

## Notification Settings

### Actions to take

Required for both alert types, and the available options differ.

For a **Scripted CIPP Alert**, this is how the alert is delivered:

* Webhook - Delivers a JSON payload to the webhook configured in [notifications.md](../../../cipp/settings/notifications.md "mention").
* PSA - Delivers a formatted payload to the PSA configured in [notifications.md](../../../cipp/settings/notifications.md "mention").
* Email - Delivers an HTML-formatted table to the email address provided in [notifications.md](../../../cipp/settings/notifications.md "mention").
* Push (notify me) - Sends a push notification to the devices you registered under [user-settings.md](../../../shared-features/menu-bar/user-settings.md "mention"). It reaches only the person who created the alert. The option is only offered once you have registered at least one device there; until then, the helper text under the field says where to enrol, and afterwards it says how many devices will be notified.

By default a scripted alert notifies you once when an item first appears or comes back, and stays quiet while the item is still there on later runs. Turn on **Notify on every run while the alert is still active** if you want still-active items sent again on every run. Items you have snoozed stay silent either way, and the switch is saved with the alert, so it is set again when you edit it.

For an **Audit Log Alert**, this is what CIPP does when a matching log entry arrives, and it can include remediation as well as notification:

* Execute a BEC Remediate - Runs the business email compromise remediation against the user in the log entry.
* Disable the user in the log entry - Immediately disables the account named in the matching log entry.
* Generate an email - Sends an email notification.
* Generate a PSA ticket - Raises a ticket in the configured PSA.
* Generate a webhook - Sends the alert to the configured webhook.

{% hint style="warning" %}
Execute a BEC Remediate and Disable the user in the log entry act on the tenant without further confirmation. Test the conditions on a narrow scope before applying them broadly.
{% endhint %}

### PSA Ticket Strategy

Shown for scripted alerts when PSA is one of the selected actions. It overrides the Link Tickets to affected Users toggle of the HaloPSA or NinjaOne integration for this alert only, which is handy for wide alerts such as users without MFA where you want to control how many tickets are raised.

| Option                             | Description                                                   |
| ---------------------------------- | ------------------------------------------------------------- |
| One ticket per affected user       | Raises a separate ticket for each user returned by the alert. |
| One consolidated ticket per tenant | Raises a single ticket per tenant listing every result.       |

Whichever option matches your current HaloPSA integration setting is labelled as the integration default.

### PSA Ticket Priority

Shown for both alert types when Generate a PSA ticket (or PSA) is one of the selected actions, and only while the HaloPSA or Syncro integration is enabled. Overrides that integration's default priority for tickets raised by this alert; for HaloPSA the list is restricted to the priorities available on the integration's Ticket Type. Leave it blank to use the integration default. NinjaOne tickets always use the priority set on the NinjaOne integration.

{% hint style="info" %}
The dropdown is shown disabled with an explanation instead of a priority list when there is nothing valid to offer: no Ticket Type is set on the integration yet, the configured Ticket Type has no SLA attached (so HaloPSA is left to apply its own priority regardless of any selection here), or the priority list could not be loaded.
{% endhint %}

### BEC containment actions to run

Shown for audit log alerts when Execute a BEC Remediate is one of the selected actions. Choose which containment actions run against the user in the log entry. Each option is listed with its impact level. Leave it empty to run the default set: reset the password, block sign-in, revoke sessions, and disable inbox rules. The instance-wide [bec-remediation.md](../../../cipp/settings/bec-remediation.md "mention") do not change this set. Actions rated Critical run without a typed confirmation when an alert triggers them.

### Custom Subject

Overrides the default notification subject with your own text. The value is prefixed with the tenant default domain name for easier filtering, giving `$TenantDomain - $CustomSubject`. Leave it blank to use the default subject format.

### Severity

Optionally label the alert Informational, Low, Medium, High or Critical so you can tell at a glance how serious it is. This works for both scripted and audit log alerts. The severity is shown in the alert email and the PSA ticket, and sent in the webhook payload. Leave it blank for no severity.

#### Escalation

Once a severity is set, turn on **Raise the severity when this alert keeps recurring** to have it raised when the same alert keeps coming back for the same tenant:

* **Escalation window in hours**: how far back occurrences are counted. At least 1 hour and never shorter than a scripted alert's own run interval, at most 720 hours (30 days). Defaults to 24.
* **Escalation steps**: use **Add Step** for each level. After this many occurrences inside the window, the severity is raised to the chosen level. For example, start at Low, go to Medium after 3 occurrences and High after 10. Add as many steps as you need (up to ten) and remove one with its delete button.
* **PSA ticket priority (optional, per step)**: shown when HaloPSA or Syncro ticketing is enabled. A ticket raised once the alert has reached that step uses this priority instead of the alert's own PSA Ticket Priority. The highest step reached that sets a priority wins. When a recurring alert adds a note to a HaloPSA ticket that is still open, that ticket is set to the step's priority too. Syncro tickets that already exist are not changed.
* **NinjaOne tickets** need no extra setting: the ticket's severity and priority follow the alert's severity (Low is Minor/Low, Medium is Moderate/Medium, High is Major/High, Critical is Critical/High). When a recurring alert adds a comment to a ticket that is still open and its severity has risen, the ticket's severity and priority are raised to match. A ticket is never lowered.

An occurrence is one notification: each matched event for an audit log alert, and each run that notifies for a scripted alert. A scripted alert that stays open without notifying again does not count. Escalation never sends extra notifications and never lowers the severity; it only changes the severity, and the PSA ticket priority where a step sets one, on notifications that were going out anyway. Each tenant is counted separately. When the severity was raised, the email and PSA ticket say what it was raised from and after how many occurrences.

### Alert Comment

Free-text information to carry with the alert, such as documentation links, FAQ references or instructions for whoever picks it up. The comment is shown in the alert notification for both alert types, with web addresses turned into clickable links and line breaks kept. Variable replacement is supported, including `%tenantfilter%`, `%tenantname%`, `%resultcount%` for the number of results that triggered the alert, and any custom variables you have defined.

Once the criteria and notification settings are complete, **Save Alert** on the Notification Settings card writes the alert. The button stays disabled until every required field is valid.

## Setting Up an Audit Log Alert

{% @storylane/embed subdomain="app" url="https://app.storylane.io/share/6wxwpjesdsrx" linkValue="6wxwpjesdsrx" %}

## Setting Up A CIPP Scripted Alert

{% @storylane/embed subdomain="app" url="https://app.storylane.io/share/9r1i7cklndrq" linkValue="9r1i7cklndrq" %}

## Available Alerts

You can review the available alerts embedded below or navigate to [https://resources.cipp.app/?tab=alerts](https://resources.cipp.app/?tab=alerts).

{% hint style="info" %}
The **Alert on Rogue Apps detected** alert checks tenants against a list of known rogue applications curated by CIPP. See [rogue-apps.md](rogue-apps.md "mention") for which applications the list contains.
{% endhint %}

{% hint style="info" %}
The **Alert on (new) potentially breached passwords** alert reports every known breach that includes an address in the tenant's domains, also when no password was exposed. Turn on **Only alert when a password was exposed** to report only breaches where the feed has a password for the account, or where the breached service leaked passwords. Turning it on closes open alerts that do not match, and turning it off again notifies about those once more. Use one setting per tenant: two breach alerts that cover the same tenant with different settings share their history, so they keep notifying about breaches you already know. The [tenant-breach-lookup.md](../../../tools/dark-web-tools/tenant-breach-lookup.md "mention") page always shows every breach.
{% endhint %}

{% hint style="info" %}
The **Alert on presence of specific app ids** alert reports any service principal in the tenant whose application id is on the list you configure. It comes pre-filled with the ConnectWise Cloud Management application ids named in the ConnectWise breach disclosure, and you can add or remove any application (client) id. Pair it with **Alert on newly added service principal credentials**, which reports every secret or certificate added to a service principal in the last six days by default, so a credential planted on a vendor's multi-tenant app is caught even when the app itself is expected.
{% endhint %}

{% hint style="info" %}
The **Alert on expiring application secrets** and **Alert on expiring application certificates** alerts take an optional list of apps to skip, by display name or application (client) id. Use it for apps that renew their own secrets or certificates, so they stop raising an alert for every credential they create.
{% endhint %}

{% hint style="info" %}
The **Alert on users who rely on SMS or voice MFA with no telephony provider** alert reports enabled member accounts whose only second factor is SMS or voice, in tenants where no SMS or voice provider is live. Microsoft stops delivering these codes itself on 1 February 2027. Turn on the switch to also include users who have other methods but still default to SMS or voice. It reads the [MFA Report](../../../identity/reports/mfa-report.md "mention") cache, so sync that report first.
{% endhint %}

{% hint style="warning" %}
The **Alert on OneDrive accounts with over-long paths** alert reads from a cache that CIPP does not refresh on a schedule, unlike most alert data. Run **Refresh CIPPDB Cache** for the **OneDrive Long Paths** cache type on the tenant from [tenants.md](../../../cipp/settings/tenants.md "mention") before relying on this alert, and again whenever you want it to reflect current data. It stores each affected user's UPN and a count of long paths only, never file or folder names.
{% endhint %}

{% hint style="info" %}
The **Alert on pending license requests from users** alert reports requests that users send with the **Ask for a license** button in Microsoft 365 apps, which Microsoft otherwise shows only under **Billing > License requests** in the admin center. Each request alerts once and resolves when it is approved or denied. A tenant that has a license request policy with its own instructions (**Billing > License requests > License request policies**) shows users those instructions instead and keeps no pending requests, so the alert finds nothing there.
{% endhint %}

{% hint style="info" %}
The **Alert on Defender devices that need attention** alert reports devices that have stopped reporting to Defender, have an unhealthy sensor or antivirus that is not active or out of date, and Intune Windows computers that are not onboarded. See [devices.md](../../../security/defender/devices.md "mention") for what raises each reason.
{% endhint %}

{% hint style="info" %}
The **Alert on Windows 365 Cloud PCs in their grace period, failed to provision or failing their connection check** alert raises one alert per Cloud PC and problem. A Cloud PC enters its grace period when its licence or provisioning policy assignment is removed, and is deprovisioned with everything on it deleted when the grace period ends, so the alert gives the date. Tenants without Windows 365 are skipped. It needs the **CloudPC.ReadWrite.All** permission, so refresh the tenant's permissions (CPV) after updating CIPP.
{% endhint %}

{% hint style="info" %}
The **Alert on Defender for Office 365 email clean-up waiting for approval** alert reports each Defender for Office 365 alert whose automated investigation has found something to remove and is waiting for a person to approve it, with a link to the incident where it can be approved or rejected. Microsoft cancels actions nobody approves after a week. It needs Defender for Office 365 Plan 2, and reports no subject, sender or recipient.
{% endhint %}

{% @cipp-external-webpage-block/cyberdrain url="https://resources.cipp.app/?tab=alerts" fullWidth="true" %}

{% include "../../../../../.gitbook/includes/feature-request.md" %}
