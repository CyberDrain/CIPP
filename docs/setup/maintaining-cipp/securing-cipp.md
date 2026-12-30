---
description: A checklist for locking down your CIPP instance, with links to the full instructions.
---

# Securing CIPP

CIPP can change settings in every tenant you manage, so protect it as carefully as your most privileged admin accounts. Work through this checklist after setup, and again whenever your team or your integrations change. Each item links to the page with the full steps.

## All Instances

### Service Account

* [ ] Require phishing-resistant Microsoft MFA at every sign-in, using a Conditional Access policy that applies only to the service account and does not exclude trusted locations. Register a method such as a passkey first, and make sure whoever runs the Setup Wizard can complete it. See [conditionalaccess.md](../installation/conditionalaccess.md "mention").
* [ ] Remove the administrator roles the account was given for setup once setup is complete, unless you manage your own tenant through CIPP and still need them. See [creating-the-cipp-service-account-gdap-ready.md](../installation/creating-the-cipp-service-account-gdap-ready.md "mention").

### CIPP Sign-in

* [ ] Create a Conditional Access policy that targets `CIPP-SSO` and requires phishing-resistant MFA. Add a compliant device or named location where your team can support it. See [conditionalaccess.md](../installation/conditionalaccess.md "mention").
* [ ] Exclude your break-glass accounts from the `CIPP-SSO` policy, so a mistake in it cannot lock those accounts out too. See [#your-cipp-sign-in-policy](../installation/conditionalaccess.md#your-cipp-sign-in-policy "mention").
* [ ] Leave **Multi-tenant mode** off unless your staff sign in from another tenant. If you need it, list the tenants that are allowed to sign in. See [sso.md](../../user-documentation/cipp/advanced/authentication/sso.md "mention").

### Roles

* [ ] Keep `admin` and `superadmin` to the few people who need them. Custom roles do not restrict either one. See [how-cipp-evaluates-roles.md](../resources/how-cipp-evaluates-roles.md "mention").
* [ ] Give everyone else `editor` or `readonly`, and use a custom role to limit what they can do and which tenants they can reach. See [roles.md](../setting-up-cipp/roles.md "mention").
* [ ] Do not rely on the **Allowed IP Range** of a role to protect `superadmin` users. Role IP ranges never apply to anyone who holds `superadmin`, even if they also hold a role that has one. Use the `CIPP-SSO` policy to limit where they sign in from.
* [ ] Assign `superadmin` by hand to at least two people, so one departure cannot lock you out. Review the list regularly and remove anyone who has left. See [cipp-users.md](../../user-documentation/cipp/advanced/authentication/cipp-users.md "mention").
* [ ] Map roles to Entra groups where you can. When someone leaves the group, they lose the role in CIPP within about 15 minutes. See [cipp-roles](../../user-documentation/cipp/advanced/authentication/cipp-roles/ "mention").
* [ ] Limit who can change the membership of those groups, because adding someone to a group gives them its role.
* [ ] If you added CyberDrain staff for a support request, remove them once the work is done. See [#granting-cyberdrain-staff-access](../../security/cipp-security-and-compliance/README.md#granting-cyberdrain-staff-access "mention").

### Partner Tenant Access

* [ ] Compare your GDAP roles with the recommended list, and avoid granting CIPP more than it needs. See [recommended-roles.md](recommended-roles.md "mention").
* [ ] If your own tenant is in CIPP, check which CIPP users can reach it. Anyone who is not limited to certain tenants by a custom role can, and custom roles do not limit `admin` or `superadmin`. See [owntenant.md](../installation/owntenant.md "mention").
* [ ] Read the emergency steps before you need them, and keep a copy somewhere you can reach without CIPP. See [emergency-access-revocation.md](emergency-access-revocation.md "mention").

### Alerts

* [ ] Set at least one email address, webhook, or PSA for notifications. CIPP warns you when a credential is added to or removed from its application, but the warning goes nowhere until a channel is set. See [notifications.md](../../user-documentation/cipp/settings/notifications.md "mention").
* [ ] Set up alerts for the tenants you manage. See [alert-configuration](../../user-documentation/tenant/administration/alert-configuration/ "mention").

### Logs

* [ ] Check the Logbook for CIPP users who were added, changed, or removed by hand. Each entry shows who made the change and their IP address. See [logs](../../user-documentation/cipp/logs/ "mention").
* [ ] Check your Entra audit logs for changes to the groups mapped to CIPP roles. The Logbook does not name the people added through a group.
* [ ] If you have a SIEM or SOC, connect it to the CIPP logs. See [siem.md](../../user-documentation/cipp/settings/siem.md "mention").

### CIPP-SAM Credentials

* [ ] Review the secrets and certificates on the CIPP-SAM application. Mark the ones you recognise as known, and revoke any you cannot account for. See [credentials.md](../../user-documentation/cipp/advanced/authentication/credentials.md "mention").

### API Clients

* [ ] Give each API client its own role and allowed IP ranges. An integration that only reports needs read access only. See [cipp-api.md](../../user-documentation/cipp/integrations/cipp-api.md "mention").
* [ ] Store client secrets in a password manager or key vault, and disable clients you no longer use.

{% hint style="warning" %}
When an AI client connects through MCP and signs a user in, it has that user's CIPP role. The role and IP ranges set on the API client do not apply.
{% endhint %}

### Backups

* [ ] Schedule automatic backups, and replicate them to storage outside your CIPP instance. See [backup.md](../../user-documentation/cipp/settings/backup.md "mention").
* [ ] Restrict who can reach downloaded and replicated backups. They leave out the CIPP-SAM credentials and integration API keys, but they do contain your CIPP users, roles, and tenant settings.

## CyberDrain-Hosted Instances

### Management Portal Accounts

The [management portal](https://management.cipp.app/) has its own access list, separate from the roles in CIPP. Anyone with **Management Access** can manage CIPP users and their roles, reset SSO, and change IP restrictions. This does not depend on their role in CIPP, so give it only to people you would trust with `superadmin`.

* [ ] On the **Users** page, check who shows **Yes** under **Management Access**. Use **Remove Management Access** for anyone who does not need it.
* [ ] When someone leaves, use **Delete User** in the management portal. It removes their access to both CIPP and the portal. If their CIPP role comes from an Entra group, remove them from the group too. Deleting them in CIPP, or removing them from the group, does not remove their management access.
* [ ] Protect the account you subscribed with, which can always sign in to the portal. Require MFA on it, including on GitHub if you sign in that way.

{% hint style="info" %}
A Conditional Access policy that targets only `CIPP-SSO` does not cover the management portal, because the portal does not sign in through that app.
{% endhint %}

### IP Restrictions

* [ ] Limit your instance to the IPv4 addresses your team connects from. The list also covers the CIPP API and MCP server, so include the outbound addresses of your PSA, automation platform, and AI clients. See [ip-restrictions.md](../setting-up-cipp/ip-restrictions.md "mention").

## Self-Hosted Instances

### Azure Access

Anyone who can manage the Azure resources behind CIPP can get around the controls inside it. The storage account holds the CIPP user list, so someone with access to its data can make themselves a superadmin. The Key Vault holds the credentials CIPP uses to reach your tenants.

* [ ] Review who has access under **Access control (IAM)** on the CIPP resource group. Include roles inherited from the subscription and any management group above it.
* [ ] Remove standing **Owner** and **Contributor** access from anyone who does not maintain CIPP. Day-to-day CIPP users need no Azure access.
* [ ] Check **Access policies** on the Key Vault. The CIPP web app needs to be listed. Remove any person who was added for a one-off task, such as a migration.
* [ ] Require MFA for everyone who can sign in to the Azure portal.

### Defaults to Leave Alone

The standard deployment already sets these. Changing them either weakens the instance or stops CIPP working.

| Setting | Leave it as | Why |
| --- | --- | --- |
| **HTTPS Only** on the web app | On | Keeps every connection to CIPP encrypted. |
| **Authentication** on the web app | As CIPP configured it | This is the CIPP sign-in. Change it from the [sso.md](../../user-documentation/cipp/advanced/authentication/sso.md "mention") page instead. |
| System-assigned identity on the web app, and its **Contributor** role on the web app itself | On, and assigned | CIPP uses it to read its credentials and manage its own sign-in settings. |
| Secure transfer and minimum TLS version on the storage account | Required, and TLS 1.2 | Refuses unencrypted and outdated connections. |
| Anonymous blob access on the storage account | Disabled | Stops anyone reading stored files without signing in. |
| Storage account key access | Enabled | CIPP connects to its storage with a key, and stops working without it. |
| Public network access on the storage account | Enabled from all networks | The web app has no private connection to the storage account, so a firewall rule cuts CIPP off from its own data. |

{% hint style="info" %}
An instance that was migrated to the new infrastructure keeps its original storage account and Key Vault, so check the storage settings above rather than assuming they are in place.
{% endhint %}
