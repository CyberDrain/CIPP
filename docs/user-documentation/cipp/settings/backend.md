---
description: Get information on and access to the backend services powering CIPP.
---

# Backend

The Backend tab provides direct links into the Azure resources that run your CIPP instance. Each card opens the relevant blade in the Azure portal in a new tab, with the subscription, resource group and resource names already resolved for your deployment, which saves hunting through the portal for them.

{% hint style="info" %}
Hosted clients do not own the underlying Azure resources, so these links will not resolve for them. Use the backend management system at [management.cipp.app](https://management.cipp.app) instead.
{% endhint %}

## Available Links

Every card carries a **Launch** button that opens the corresponding Azure portal blade.

| Card                    | Description                                                                                                                                                   |
| ----------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Resource Group          | The container holding all CIPP resources in your tenant, with the exception of the SAM application, which lives outside it.                                   |
| Key Vault               | The secrets store holding saved authentication details, including the SAM application credentials and integration API keys. Access is not granted by default. |
| Web App (Overview)      | The container's status, performance and usage, and the controls to stop, start, and restart the instance.                                                      |
| Web App (Configuration) | The application settings (environment variables) that control instance behaviour.                                                                            |
| App Service Plan        | The plan that provides the web app's compute, where it can be scaled up or out.                                                                              |
| Cloud Shell             | Opens an Azure Cloud Shell session in a new window, preset to PowerShell.                                                                                     |

Users and roles are managed from the Authentication pages, and updates from Container Management.

{% hint style="warning" %}
Stopping the web app halts all CIPP background processing, including scheduled tasks, alerts, and standards runs. Restarting it is usually the safer option when troubleshooting.
{% endhint %}

{% hint style="info" %}
Application settings are edited on the Web App (Configuration) blade. Microsoft's [general settings documentation](https://learn.microsoft.com/en-us/azure/app-service/configure-common?tabs=portal#configure-general-settings) covers how they are changed.
{% endhint %}

## Cloud Shell

The Cloud Shell card behaves slightly differently from the others. **Launch** opens a PowerShell Cloud Shell in a separate browser window rather than a tab, and a second button, **Command Reference**, opens a flyout containing ready-made commands for your instance.

The commands in the flyout are generated with your own resource group and web app names already substituted, so they can be copied straight into the shell.

| Command            | Purpose                                                                                                         |
| ------------------ | --------------------------------------------------------------------------------------------------------------- |
| Web App Config     | Returns the web app's name, state, location, and kind.                                                           |
| Container Config   | Returns the container image and registry settings.                                                              |
| Watch Web App Logs | Streams the web app log tail live, which is the quickest way to watch what CIPP is doing during a reproduction. |

{% hint style="info" %}
The **Command Reference** button is unavailable on hosted instances, since the commands operate on Azure resources a hosted client does not own.
{% endhint %}

{% include "../../../../.gitbook/includes/feature-request.md" %}
