---
hidden: true
noIndex: true
description: Choose which tenants Account Monitoring checks and what happens when an account is flagged.
---

# Monitoring Settings

The **Monitoring Settings** tab of [Flagged Accounts](flagged-accounts.md) sets which tenants are checked and what CIPP does when an account is flagged. The settings apply to the whole instance.

| Setting                                       | What it does                                                                                                                                                  |
| --------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Included tenants                              | The tenants, tenant groups or All Tenants to check.                                                                                                           |
| Excluded tenants                              | Tenants or tenant groups to leave out, for example when All Tenants is included.                                                                              |
| Start a BEC investigation from level          | A flagged account that reaches this level gets a [Business Email Compromise](README.md) case. Leave empty to never start one automatically. |
| Also remediate automatically from level       | A flagged account that reaches this level gets a case, and CIPP runs the containment actions on it. Leave empty to never remediate automatically. |
| Accounts excluded from automatic remediation  | User principal names of break-glass and service accounts. `*` is a wildcard, so `svc-*@contoso.com` covers every account that starts with `svc-`. These accounts are still flagged and can still get a case. |
| Alert destinations                            | Where alerts go: **Webhook**, **Email**, **PSA**, or any combination. Each uses the address, webhook or PSA set under the notification settings. With none chosen, no alerts are sent. |
| Alert when logs ingestion is failing or behind more than 1 hour | Sends one alert when collecting a monitored tenant's logs failed, was disabled due to errors, or is more than an hour behind. The tenant is not reported again until its logs have been collected in between. See [Monitoring Status](monitoring-status.md). |

Select **Save** on the **Account Monitoring** card to store these settings.

{% hint style="warning" %}
Automatic remediation runs with no one reviewing the account first, and nobody at CyberDrain reviews flagged accounts. The actions switched on under BEC Remediation Defaults can include resetting the password and blocking sign-in. Choose a level for it only when you accept that.
{% endhint %}

## Rules

Under **Rules** on the **Account Monitoring** card is one switch per finding. A finding that is switched off no longer flags accounts or adds to a level. Switching a finding off does not change accounts that are already flagged.

## BEC Remediation Defaults

The **BEC Remediation Defaults** card has one switch per containment action, with its impact and what it does. The actions switched on here run on an account that reaches the remediation level. They are the same list as [BEC Remediation Defaults](../../../cipp/settings/bec-remediation.md): a change made here also changes which actions start selected on a BEC case, and it has its own **Save**.

Accounts on the audit log alert exclusion list are also never remediated automatically.

Remediation runs once for a flagged account. Each action and its result is shown in the account's information panel on the Flagged Accounts tab and in the alert.

Changing these settings requires the `CIPP.AppSettings.ReadWrite` permission. Every save is recorded in the logbook.

{% include "../../../../../.gitbook/includes/feature-request.md" %}
