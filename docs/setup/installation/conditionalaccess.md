---
description: Set up your Conditional Access policies for CIPP.
---

# Conditional Access Configuration

CIPP is affected by Conditional Access in three places: the CIPP service account in your partner tenant, your technicians signing in to CIPP, and the Conditional Access policies in each client tenant. Each needs its own configuration, covered in the sections below.

| Policy                     | Applies to                                             | Protects                                                                                                         |
| -------------------------- | ------------------------------------------------------ | ---------------------------------------------------------------------------------------------------------------- |
| CIPP service account       | The CIPP service account only                          | The account that authorises CIPP's access to your tenants when you run the Setup Wizard or refresh permissions. |
| CIPP sign-in               | Your technicians and anyone else listed as a CIPP user | Sign-in to the CIPP portal itself, through the `CIPP-SSO` enterprise app.                                       |
| Client tenant exclusions   | Your partner tenant, in each client's policies         | CIPP's access to client tenants through GDAP.                                                                    |

## Your CIPP Service Account Policy

The CIPP service account signs in interactively only when you run the [executing-the-setup-wizard.md](executing-the-setup-wizard.md "mention") or refresh CIPP's permissions. Everything CIPP does afterwards runs through the CIPP-SAM app and your GDAP relationships. The account gets a dedicated policy so that nothing else in your tenant weakens or blocks it.

{% hint style="warning" %}
The service account must use **Microsoft** MFA. Third-party MFA providers such as Duo do not satisfy Microsoft's partner security requirements. See [creating-the-cipp-service-account-gdap-ready.md](creating-the-cipp-service-account-gdap-ready.md "mention").
{% endhint %}

{% stepper %}
{% step %}
### Open Conditional Access

Browse to the [Conditional Access Policies](https://entra.microsoft.com/#view/Microsoft_AAD_ConditionalAccess/ConditionalAccessBlade/~/Policies) page in the Microsoft Entra admin center.
{% endstep %}

{% step %}
### Exclude the Service Account From Existing Policies

Open **each** existing policy and add the CIPP service account under **Users** > **Exclude**. The dedicated policy in the next step then becomes the only policy that applies to it.
{% endstep %}

{% step %}
### Create the Service Account Policy

Create a new policy named **CIPP Service Account Conditional Access Policy** with these settings:

| Setting           | Value                                                                                         |
| ----------------- | --------------------------------------------------------------------------------------------- |
| Users             | **Include** > **Select users and groups** > the CIPP service account. No exclusions.          |
| Target resources  | **Resources** > **Include** > **All resources**. In older Entra screens this is **All cloud apps**. |
| Network           | Not configured. Do not exclude trusted locations.                                             |
| Grant             | **Grant access** > **Require authentication strength** > **Phishing-resistant MFA**.         |
| Session           | **Sign-in frequency** > **Every time**.                                                       |

Set **Enable policy** to **On** and save.
{% endstep %}
{% endstepper %}

{% hint style="info" %}
**Require authentication strength** replaces the older **Require multifactor authentication** grant control. The built-in **Phishing-resistant MFA** strength accepts only methods such as a passkey, a FIDO2 security key, or Windows Hello for Business. Register one for the service account before you turn the policy on, and make sure whoever runs the Setup Wizard can complete it with that account.
{% endhint %}

## Your CIPP Sign-in Policy

Technicians sign in to CIPP through the `CIPP-SSO` app registration in your partner tenant. Your existing policies that target all resources already apply to it. A policy that targets `CIPP-SSO` lets you add requirements for CIPP alone, such as a compliant device, a named location, or phishing-resistant MFA.

`CIPP-SSO` only confirms who is signing in. It has no access to tenant data, so a policy on it controls who can reach the portal and has no effect on the work CIPP does in your tenants. See [sso.md](../../user-documentation/cipp/advanced/authentication/sso.md "mention").

{% stepper %}
{% step %}
### Create the Sign-in Policy

Create a new policy, for example **CIPP Sign-in**, with these settings:

| Setting           | Value                                                                                                     |
| ----------------- | --------------------------------------------------------------------------------------------------------- |
| Users             | **Include** the technicians who use CIPP, or a group containing them. Exclude your break-glass accounts. |
| Target resources  | **Resources** > **Include** > **Select resources** > **CIPP-SSO**.                                       |
| Conditions        | Optional. For example, locations, device platforms, or sign-in risk.                                      |
| Grant             | **Grant access** > **Require authentication strength** > **Phishing-resistant MFA**, plus any device requirements you use. |

Set **Enable policy** to **On** and save.
{% endstep %}

{% step %}
### Check the Policy Applies

Sign in to CIPP with a technician account, then open the sign-in logs in the Microsoft Entra admin center. The sign-in shows **CIPP-SSO** as the application, and the **Conditional Access** tab lists your new policy.
{% endstep %}
{% endstepper %}

{% hint style="info" %}
`CIPP-SSO` exists only on instances that have completed authentication setup. If you cannot find it, see [sso.md](../../user-documentation/cipp/advanced/authentication/sso.md "mention").
{% endhint %}

### Require Global Secure Access

If your technicians use Microsoft Entra Global Secure Access, you can allow sign-in to CIPP only from devices whose traffic goes through it. A stolen password or session from any other device is then refused at sign-in. This needs Microsoft Entra ID P1 in your partner tenant.

{% stepper %}
{% step %}
### Turn On Global Secure Access Signaling

In the Microsoft Entra admin center, open **Global Secure Access** > **Settings** > **Session management** > **Adaptive access** and turn on Global Secure Access signaling for Conditional Access.
{% endstep %}

{% step %}
### Enable the Microsoft Traffic Profile

Open **Global Secure Access** > **Connect** > **Traffic forwarding**, enable the **Microsoft traffic profile**, and assign it to your technicians. Install the Global Secure Access client on their devices, or connect the office as a remote network.
{% endstep %}

{% step %}
### Create the Policy

Create a new policy, for example **CIPP Sign-in: Global Secure Access**, with these settings:

| Setting           | Value                                                                                                     |
| ----------------- | --------------------------------------------------------------------------------------------------------- |
| Users             | **Include** the technicians who use CIPP, or a group containing them. Exclude your break-glass accounts. |
| Target resources  | **Resources** > **Include** > **Select resources** > **CIPP-SSO**.                                       |
| Network           | **Include** > **Any network or location**. **Exclude** > **All Compliant Network locations**.            |
| Grant             | **Block access**.                                                                                         |

Set **Enable policy** to **Report-only** and save.
{% endstep %}

{% step %}
### Check, Then Turn It On

Sign in to CIPP from a device with the client connected, then open the sign-in logs. The **Report-only** tab shows the policy as **Report-only: Not applied**. A sign-in from a device without the client shows **Report-only: Failure**. Once every technician's sign-ins pass, set **Enable policy** to **On**.
{% endstep %}
{% endstepper %}

{% hint style="warning" %}
AI clients that connect to CIPP through MCP and run in their provider's cloud renew the user's sign-in from outside your network, so this policy blocks them. Check their sign-ins while the policy is in report-only mode. API clients that use a client ID and secret are not affected.
{% endhint %}

## Clients' Conditional Access Policies

GDAP is affected by your clients' Conditional Access policies. To make sure CIPP can reach your clients, exclude your partner tenant from each client policy, as [Microsoft recommends](https://learn.microsoft.com/en-us/partner-center/gdap-faq#what-is-the-recommended-next-step-if-the-conditional-access-policy-set-by-the-customer-blocks-all-external-access-including-csps-access-aobo-to-the-customers-tenant).

{% stepper %}
{% step %}
### Open the Client's Conditional Access

Browse to your client's [Conditional Access Policies](https://entra.microsoft.com/#view/Microsoft_AAD_ConditionalAccess/ConditionalAccessBlade/~/Policies) page in the Microsoft Entra admin center.
{% endstep %}

{% step %}
### Add the Service Provider Exclusion

For each policy, add an exclusion under **Users** > **Exclude** with these settings:

* **Guest or external users**
* **Service provider users**
* **Select**, then enter your partner tenant ID. If you do not know your tenant ID, you can look it up at [whatismytenantid.com](https://whatismytenantid.com/).
{% endstep %}
{% endstepper %}

{% hint style="warning" %}
If you run a tenant in Direct Tenant mode, exclude the CIPP service account for that tenant instead of adding the tenant exclusion. A direct tenant that uses Security Defaults has nothing to exclude: see [#direct-tenants-with-security-defaults](gdap-invite-wizard.md#direct-tenants-with-security-defaults "mention").

If you have already onboarded the tenant and see access issues, you can use the **Add service provider exception to policy** action on [list-policies](../../user-documentation/tenant/conditional/list-policies/ "mention").
{% endhint %}
