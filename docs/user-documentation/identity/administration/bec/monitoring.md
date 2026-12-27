---
hidden: true
noIndex: true
description: Choose which tenants Account Monitoring covers, set what happens when an account is flagged, and check that logs are coming in.
---

# Automated Monitoring

The **Monitoring** tab of [Business Email Compromise](README.md) is where you choose which tenants Account Monitoring covers, set what happens when an account is [flagged](flagged-accounts.md), and check that CIPP is collecting each tenant's logs. It follows the tenant selector, and lists every tenant when All Tenants is selected.

## Adding Tenants

Select **Add tenant**, choose what to monitor and set the settings below. You can choose:

* **All Tenants**, which covers every tenant.
* A **tenant group**, which covers its members.
* One or more **tenants**.

A tenant's own settings replace those of its tenant group, and a tenant group's settings replace those of All Tenants. A tenant with its own settings holds a full copy, so later changes to the tenant group or All Tenants no longer reach it.

| Setting                                                         | What it does                                                                                                                                                                             |
| --------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Start a BEC investigation from level                            | A flagged account that reaches this level gets a [Business Email Compromise](README.md) case. Leave empty to never start one automatically.                                              |
| Also remediate automatically from level                         | A flagged account that reaches this level gets a case, and CIPP runs the containment actions on it. Leave empty to never remediate automatically.                                        |
| Accounts excluded from automatic remediation                    | User principal names of break-glass and service accounts. `*` is a wildcard, so `svc-*@contoso.com` covers every account that starts with `svc-`. These accounts are still flagged.      |
| Accounts that are not monitored                                 | User principal names of your own admin and service accounts in the tenant. `*` is a wildcard. Nothing these accounts do is checked or flagged, so keep the list short. |
| Alert destinations                                              | Where alerts go: **Webhook**, **Email**, **PSA**, or any combination. With none chosen, no alerts are sent.                                                                              |
| Send alert on any flagged account                               | Sends the alert as soon as an account is flagged, at any level. When off, the alert is only sent once a BEC case or automatic remediation starts for the account. |
| Alert when logs ingestion is failing or behind more than 1 hour | Sends one alert when collecting the tenant's logs failed or is more than an hour behind.                                                                    |
| Rules                                                           | One switch per finding. A finding that is switched off no longer flags accounts or adds to a level.                                                                                      |

{% hint style="warning" %}
Automatic remediation runs with no one reviewing the account first, and nobody at CyberDrain reviews flagged accounts. The actions it runs are set under **BEC Remediation Defaults**, linked at the top of the tab, and can include resetting the password and blocking sign-in.
{% endhint %}

## What the Table Shows

The table has a row for All Tenants and for each tenant group that has settings, followed by one row per monitored tenant. A tenant that follows shared settings shows where they come from after its name, for example **Contoso (via All Tenants)**.

| Column           | Meaning                                                                                                                                              |
| ---------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------- |
| Name             | The tenant, tenant group or All Tenants.                                                                                                             |
| Health           | **2 healthy** when both logs are coming in, otherwise **1/2 healthy** or **0/2 healthy**, **Paused** or **Conflict**. For All Tenants and tenant groups, how many of their tenants are healthy. |
| Active Directory | The status of the sign-in and directory logs.                                                                                                        |
| Exchange         | The status of the Exchange logs.                                                                                                                     |
| Learning         | **Learning** while CIPP reads where the tenant's accounts signed in from over the last 30 days, then **Learned**.                                    |
| Last Collected   | When CIPP last collected the tenant's logs.                                                                                                          |

Select a row to see its health, any error, and the settings that apply to it.

| Log status             | Meaning                                                                                                                                 |
| ---------------------- | --------------------------------------------------------------------------------------------------------------------------------------- |
| Healthy                | CIPP collected the logs in the last 15 minutes.                                                                                         |
| Behind                 | CIPP has not collected the logs for more than 15 minutes.                                                                               |
| Failed                 | The last attempt ended in an error, shown in the row's panel. CIPP keeps trying, waiting longer between attempts while it keeps failing, and never switches the tenant off. |
| Starting               | CIPP is starting to collect the logs.                                                                                                   |

A tenant in more than one tenant group with settings shows **Conflict** and is not monitored. Its panel names the groups. Select **Customise for this tenant** to give it settings of its own.

## Learning

While a tenant is **Learning**, findings that depend on an account's sign-in history are listed on the account but add no points to its score. The same goes for a sign-in from an app or browser that is new to the tenant during the tenant's first 7 days. The history comes from the Entra sign-in log where the tenant has Microsoft Entra ID P1 or P2, and from the audit log otherwise.

An account created after the tenant is **Learned** has no history yet. For its first 14 days or 10 sign-ins, whichever comes first, the same rule applies to that account. Impossible travel and sign-ins from a risky address always count, also while learning.

CIPP also learns which apps and browsers the tenant's accounts sign in with. For the first 7 days, a sign-in from an app or browser nobody in the tenant has used does not flag the account unless something else was found as well.

## Actions

| Action                    | What it does                                                                                                                                                                     |
| ------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Edit settings             | Changes the settings of All Tenants, a tenant group, or a tenant that has its own. For All Tenants and tenant groups it also offers **Remove All Tenants rule** or **Remove tenant group rule**. |
| Customise for this tenant | Copies the settings a tenant follows into settings of its own, which you can then change.                                                                                        |
| Pause                     | Stops collecting logs until resumed. Pausing All Tenants or a tenant group pauses every tenant that follows its settings.                                                        |
| Resume                    | Starts collecting again, and tries a tenant that failed again straight away. Collection continues from where it stopped, up to 7 days back.                             |
| Remove                    | Removes a tenant's own settings. The tenant goes back to its tenant group or All Tenants, or is no longer monitored when neither covers it.                                      |
| View learning status      | Shows whether CIPP is still learning the tenant, when learning started and finished, how many accounts it learned, and the error if learning failed.                             |
| View known sign-in locations | Lists every address each account in the tenant is known to sign in from, with its country and network, when it was first and last used, and how often. A sign-in from an address not in this list is new for the account. |
| Reset learning            | Forgets the known sign-in locations of every account in the tenant and learns them again from the last 30 days. Use it after a tenant-wide change such as a new office or VPN.    |

{% include "../../../../../.gitbook/includes/feature-request.md" %}
