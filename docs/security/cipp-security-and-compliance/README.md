---
description: >-
  Explore CIPP’s security measures, data privacy practices, and CyberDrain’s
  approach to global security frameworks designed to protect client data and
  ensure compliance.
---

# CIPP Security and Compliance

CIPP was built with a security-first approach. Each CIPP instance is hosted in its own Azure resource group, with dedicated resources to ensure full separation between instances. Here’s an overview of the measures in place and decisions designed to keep your client data secure and support your compliance needs

### Security Measures

* **Single Sign-On:** Access to CIPP is secured with EntraID SSO only, reducing the risks associated with inactive or stale local accounts.
* **Mandatory MFA:** All communication with Microsoft within CIPP requires multi-factor authentication, which cannot be disabled, ensuring every interaction is securely verified.
* **No-Knowledge Default:** CIPP operates on a no-knowledge model, meaning our employees don’t have access to your instance unless explicitly granted. See [#granting-cyberdrain-staff-access](./#granting-cyberdrain-staff-access "mention").

### Granting CyberDrain Staff Access

CyberDrain staff cannot sign in to your CIPP instance until someone in your organisation adds them. When CyberDrain support needs to look at your instance, add the staff member in the same way as any other CIPP user, on the [cipp-users.md](../../user-documentation/cipp/advanced/authentication/cipp-users.md "mention") page:

* **Single-tenant sign-in (the default):** create an account for them in your partner tenant, or invite their `@cyberdrain.com` address as a guest, then assign that account a role.
* **Multi-tenant sign-in:** add their `@cyberdrain.com` address and assign a role. No guest invitation is needed. See [sso.md](../../user-documentation/cipp/advanced/authentication/sso.md "mention") for switching between the two.

Only a user with the **superadmin** role can add CIPP users or change their roles by hand. Access can also come from an Entra group mapped to a CIPP role, so anyone who can change the membership of a mapped group can grant access too. Assign the lowest role that covers the work, and remove the user once it is done.

**Logging and notification**

* Adding, changing, or removing a CIPP user by hand is recorded in the [Logbook](../../user-documentation/cipp/logs/README.md), with the name and IP address of the person who made the change.
* Access granted through an Entra group appears in the Logbook only as a count of users added or updated. Which account was added to the group is recorded in your Entra audit logs.
* Changes to CIPP users are not one of the log types you can choose on the [notifications.md](../../user-documentation/cipp/settings/notifications.md "mention") page, so no alert is sent. Check the CIPP Users page or the Logbook to see who has access.

### Communication and Data Privacy.

* **Modern Tech Stack:** CIPP is developed with PowerShell and React.js, leveraging Azure services like Static Web Apps, Storage Accounts, Azure Functions, and Key Vault for a secure environment.
* **Encrypted Communication via Azure Static Web Apps:** All data interactions are routed through Azure Static Web Apps, providing secure, encrypted connections between services
* **Data Privacy:** Your data is never sold or shared. Period.

### Logging and Controls

Data is hosted in the CyberDrain B.V. (Chamber of Commerce number 86594893) Azure Tenant. Subscribers hosted by CyberDrain can receive the following technical compliance information:

* Documentation regarding the current Secure Score state of the CyberDrain Azure Tenant
* Subscribers can connect their SIEM/SOC directly to their own security group or Azure Storage account to be aware of any changes made to the environment.

### **CyberDrain's Commitment to** Global Security Standards

At CyberDrain, security is our top priority. To strengthen this commitment, we’re actively working towards ISO/IEC 27001 certification—a globally recognised standard for managing information security. Here’s why ISO/IEC 27001 is a great fit for us and our clients:

* **International Standard**: ISO/IEC 27001 is a widely respected benchmark for information security, underscoring our dedication to rigorous data protection.
* **Holistic Security**: Covering people, processes, and technology, ISO/IEC 27001 enables us to manage sensitive information and mitigate risks across all areas of our operations.
* **Client-Centred Focus**: With a strong emphasis on risk management and data protection, ISO/IEC 27001 aligns closely with our commitment to safeguarding client information.

For the latest on our ISO/IEC 27001 certification please see the [CyberDrain Trust Center](https://trust.cyberdrain.com/) where you can subscribe to updates.
