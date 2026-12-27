---
hidden: true
noIndex: true
description: See which accounts CIPP flagged as possibly compromised in a tenant.
---

# Flagged Accounts

Account Monitoring is part of [Business Email Compromise](README.md). It checks the sign-ins and the directory and Exchange changes of the tenants you include, and flags accounts that look compromised. The **Flagged Accounts** tab of the Business Email Compromise page lists the flagged accounts of the tenant chosen in the tenant selector, or of every tenant when All Tenants is selected.

{% hint style="warning" %}
The checks are automatic. Nobody at CyberDrain reviews flagged accounts, so review each one yourself.
{% endhint %}

Tenants are added on the [Automated Monitoring](monitoring.md) tab, which also shows whether CIPP is collecting each tenant's logs. A tenant needs unified audit logging turned on, and it can take several minutes before activity in a tenant reaches CIPP.

## What the Table Shows

| Column     | Meaning                                                                                                                             |
| ---------- | ----------------------------------------------------------------------------------------------------------------------------------- |
| Tenant     | The tenant the account is in.                                                                                                       |
| User       | The flagged account.                                                                                                                |
| Level      | **Low**, **Medium**, **High** or **Critical**, from everything found for the account within 24 hours.                               |
| Score      | The points behind the level. Each kind of finding counts once.                                                                      |
| First Flagged | When the account was first flagged.                                                                                                 |
| Last Flagged | The latest finding for the account in that 24 hours.                                                                                |
| Case Id    | The [Business Email Compromise](README.md) case that was started, if the level reached the one set for it in the settings.  |
| Remediated | Whether CIPP ran containment actions on the account automatically.                                                                  |

The filters above the table narrow it to **Critical level**, **High level** or **Remediated automatically**.

## Actions

| Action                  | What it does                                                                                                       |
| ----------------------- | ------------------------------------------------------------------------------------------------------------------ |
| Open BEC case           | Opens the case that was started for the account. Shown when there is one.                                          |
| Start BEC investigation | Starts a [Business Email Compromise](README.md) investigation for the account. Shown when there is no case. |

## Findings for an Account

Select a row to open the information panel for the account. It shows why the account was flagged, laid out like the header of a BEC case:

* The score and level, with the score each level starts at.
* Each finding with the points it added and how many times it happened.
* What CIPP did: whether it started a BEC investigation and whether automatic remediation ran.
* **What was found**: each finding with when it happened and, for a sign-in, the address, country and network it came from.
* **Remediation taken**: the containment actions CIPP ran and the result of each. Shown only when remediation ran.

A score is a prompt to look, not a verdict. Use **Open BEC case** or **Start BEC investigation** to investigate and contain the account.

## What Is Checked

| Finding                                                              | Uses the account's sign-in history |
| -------------------------------------------------------------------- | ---------------------------------- |
| Session moved to another country, or to a proxy or hosting network   | Yes                                |
| Sign-in from a proxy, hosting provider or blocked address            | Yes                                |
| Sign-in after a password spray from the same address                 | Yes                                |
| Sign-in from a new country and network                               | Yes                                |
| Device code sign-in from a new network                               | Yes                                |
| Impossible travel                                                    | Yes                                |
| Sign-in from an app or browser nobody in the tenant has used         | Yes                                |
| Sign-in method added after a flagged sign-in                         | No                                 |
| Mailbox rule, forwarding or access changed after a flagged sign-in   | No                                 |
| Suspicious inbox rule                                                | No                                 |
| Mail forwarded to an outside address                                 | No                                 |
| Consent to an app with risky permissions, or to a known rogue app    | No                                 |
| Secret or certificate added to an app                                | No                                 |
| User added to an admin role                                          | No                                 |
| Risky mail flow rule                                                 | No                                 |

"After a flagged sign-in" means within 24 hours of it.

An account is flagged when one of these is found: a sign-in after a password spray, a suspicious inbox rule, mail forwarded to an outside address, consent to a risky or rogue app, a user added to an admin role, or a risky mail flow rule. Any other finding flags the account only together with a second, different finding within 24 hours.

A proxy or hosting network counts the first time an account signs in from it. Services such as iCloud Private Relay or a VPN give out a new address for every sign-in, so later sign-ins from the same network are not found again. An address on a block list is always found.

A session only counts when it moves to a network the account has not used before, and that network is in another country or is a proxy, hosting or blocked network. Impossible travel only counts between two countries.

CIPP learns where each account normally signs in from when a tenant is added; see [Learning](monitoring.md#learning).

A sign-in from a country covered by an approved trip in [Vacation Mode](../vacation-mode/README.md) is not flagged as a new country or as impossible travel.

## Accounts That Are Not Checked

Activity by accounts from outside the tenant is ignored: guests, and accounts whose domain is not one of the tenant's own, such as a partner's technicians working through GDAP.

Accounts on the **Accounts that are not monitored** list in the [settings](monitoring.md) are ignored as well.

## Alerts

Each flagged account sends one alert to the destinations chosen on the [Automated Monitoring](monitoring.md) tab. The level is sent to the PSA as the severity. The alert lists what was found and what CIPP did automatically.

{% include "../../../../../.gitbook/includes/feature-request.md" %}
