---
description: >-
  Keeping CIPP up-to-date ensures you have the latest features, security
  patches, and bug fixes.
---

# Updating Versions

{% hint style="info" %}
## **CyberDrain Hosted Clients**

CyberDrain-hosted instances update according to the **Update Checks** settings on CIPP > Advanced > Container Management > [status.md](../../user-documentation/cipp/advanced/container-management/status.md "mention"), the same as a self-hosted instance. The steps below apply to you too. After an update, run a permissions check via CIPP > Settings > Application Settings > [permissions.md](../../user-documentation/cipp/settings/permissions.md "mention") so any newly added permissions are accounted for.
{% endhint %}

Update your CIPP instance to the latest release using the following instructions:

{% stepper %}
{% step %}
### Log in to CIPP

Log in to CIPP as a superadmin account
{% endstep %}

{% step %}
### Open Container Management

Go to CIPP -> Advanced -> Container Management -> [status.md](../../user-documentation/cipp/advanced/container-management/status.md "mention")
{% endstep %}

{% step %}
### Update Management

Set your auto-update settings or press the "Check now" button to check for updates and install them.

{% hint style="info" %}
You can optionally change which Release Channel you target for updates. Use caution when running Dev or Nightly as these can contain untested changes.
{% endhint %}
{% endstep %}
{% endstepper %}

{% hint style="warning" %}
Instances still on the Function App and Static Web App infrastructure have no Container Management page and no longer receive CIPP updates. Move to the new infrastructure first, see [migrating-to-the-new-infrastructure.md](migrating-to-the-new-infrastructure.md "mention").
{% endhint %}
