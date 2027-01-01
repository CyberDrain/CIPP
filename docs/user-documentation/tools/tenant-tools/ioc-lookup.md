---
hidden: true
noIndex: true
---

# IOC Lookup

When a vendor or a security advisory publishes indicators of compromise (IOCs), such as the IP addresses an attacker used, the IOC Lookup checks whether any of your tenants had activity from them. The result is written for anyone to read: which accounts to check, and whether someone actually got in.

Starting, repeating or deleting a lookup needs the `Identity.User.ReadWrite` permission. Viewing results needs `Identity.User.Read`.

## Starting a lookup

Select **New lookup** and fill in:

* **Start from a published incident:** choose an incident from the [MSP IOC collection](https://github.com/CyberDrain/MSP-IOC-Collection) to fill in its name and indicators. You can still change them before starting. The note under the field says what to keep in mind for that incident and, when the incident gives one, when the reported activity started and ended. The period to search is then set to start at least a day before the reported start.
* **Name:** something to recognise the lookup by, for example the vendor and the date of the advisory.
* **Indicators, one per line:** what to look for. You can enter
  * IP addresses, for example `192.34.22.4`. Addresses written so they cannot be clicked, such as `192.34.22[.]4`, are read as normal addresses.
  * IPv4 ranges from `/16` to `/32`, for example `102.206.48.0/22`.
  * User agents (the program that signed in), for example `Python-urllib/3.6`. A sign-in matches when its user agent contains the text as you wrote it, so `Python-urllib/3.6` finds only that version. Enter `Python-urllib` to find every version.
  * Application ids.
  * App names, written as `AppName: Foxit`. Apps in the tenant whose name starts with it are checked the same way as an application id.
  * The start of user names, written as `UserName: zz`. Accounts whose sign-in name or display name starts with it are checked.
  You can paste straight from an advisory: bullets, numbering, labels such as `IP:` and bold, code or quote marks around a value are removed.
* **Import from JSON:** adds the indicators from a file to the ones already entered. The file holds a list of indicators, or an `indicators` list.
* **Tenants to search:** All Tenants, or the tenants you choose.
* **How far back to search:** 1 to 30 days.

A lookup takes up to 500 indicators. The search runs in the background and can take a few minutes per tenant.

## Reading the results

The list shows each lookup with what it looked for, such as "12 IP addresses, 1 app id", and its outcome: **Nothing found**, or the number of tenants where something was found. Select **View results** on a lookup to open it. While tenants are still being searched the page updates by itself.

The results page shows:

* **What we found** lists each tenant with a finding and one sentence that sums it up. Open a tenant to see what happened there: every sign-in, action and app change with its time, account, address and result.
  Rows about an app have the action **Start NHI compromise investigation**, which opens a compromise investigation for that app in that tenant.
* **What we checked, and how** lists each check that was done and in how many tenants it was completed. A check that could not be completed everywhere names the tenants and the reason, so you know where the result may be missing something.
* **What we looked for** shows the period, the tenants and the indicators.

## Executive report

Select **Executive Report** on the results page to create a PDF for the management of one tenant. Choose the tenant at the top of the preview; tenants with a finding are listed first. Each report covers only that tenant, so you can send every customer its own.

The report says in plain language what was checked and why, whether anything was found, what happened, what is recommended and what the check does and does not cover. A tenant that is still being searched has no report yet.

## What is checked

| Indicator | What CIPP checks in each tenant |
| --- | --- |
| IP address | Sign-ins from the address, and anything done from it according to the Microsoft 365 audit log. |
| IP range | Sign-ins from any address in the range. Addresses in the range that signed in are then also looked up in the audit log. |
| User agent | Sign-ins made with that program. |
| User name | Sign-ins by accounts whose sign-in name starts with it, accounts in the tenant whose sign-in name or display name starts with it (deleted accounts too), who created or changed those accounts and what they changed in the directory. |
| Application id or app name | Sign-ins by or through the app, whether the app is installed in the tenant, when it was added, what it is allowed to do, secrets and certificates added to it in the period (on the app or on its registration), changes made to it (consent, new secrets or certificates, settings) and what the app itself changed in the directory. |

Sign-ins always cover interactive sign-ins, non-interactive sign-ins and app sign-ins. When a partner, such as a distributor or another MSP, signs in to a customer tenant through partner access, Microsoft hides the last part of the address in the customer's log, for example `38.179.74.XXX`. CIPP still finds such a sign-in when the part that is shown fits an indicator, and notes that the full address is hidden.

When a tenant has more than 2,000 matches, the newest matches of each indicator are kept in turn, so a busy address does not push out an account or app that was found only once. The sign-in log needs Microsoft Entra ID P1 or P2 in the tenant. Tenants without it are still checked in the other ways, and the results say that sign-ins could not be checked there.

CIPP keeps who signed in or acted, when, from where and which operation it was. It does not keep what a file or message was, and it does not search mail.

## Other actions

* **Search again** runs the same indicators against the same tenants as a new lookup.
* **Delete lookup** removes the lookup and its results.
