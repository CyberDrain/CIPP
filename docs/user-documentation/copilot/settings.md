# Copilot Settings

This is a simple table view of Microsoft 365 Copilot tenant settings for the selected tenant, mirroring the Copilot policy settings found in the Microsoft 365 admin center. The settings covered are:

* Pin Microsoft 365 Copilot Chat
* Block Copilot Access to Open Content
* Designer Image Generation
* Allow web search in Copilot
* Admin Copilot in Microsoft 365 Admin Center
* Anthropic Models in Copilot: whether all users or no users can use Anthropic models. A selection of specific users and groups made in the Microsoft 365 admin center is shown, but has to be edited there. Allowing all users accepts Microsoft's terms for Anthropic models on behalf of the tenant.
* Anthropic Model Hosting (EU tenants only): whether users can only use Anthropic models hosted within the EU, or also models hosted outside it.
* OpenAI-Operated Models in Copilot: whether all users or no users can use models that OpenAI runs itself, rather than OpenAI models hosted by Microsoft.
* Flex Routing Outside the EU at Peak Times (EU tenants only): whether Microsoft may process Copilot requests outside the EU when demand is high.

{% hint style="info" %}
Changing flex routing needs the AI Administrator role: in the GDAP relationship, or on the account CIPP signs in with for direct tenants.
{% endhint %}

## Table Details

| Column  | Description                                                                                                                                                                                                                         |
| ------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Setting | The name of the Microsoft 365 Copilot tenant setting.                                                                                                                                                                               |
| State   | The setting's current configured state, for example Enabled, Disabled, or Not configured. The web search setting reports its three-state value instead, and a setting CIPP could not read from the tenant shows **Unable to read**. |

## Table Actions

<table><thead><tr><th>Action</th><th>Description</th><th data-type="checkbox">Bulk Action Available</th></tr></thead><tbody><tr><td>Set Status</td><td>Changes the selected setting's state. For most settings, prompts for a desired state: Enabled, Disabled, or Not configured. The web search setting is a three-state policy, so it instead offers the same options as the Microsoft 365 admin center: enabled in both Microsoft 365 Copilot and Microsoft 365 Copilot Chat, disabled in both, or disabled in Microsoft 365 Copilot Work mode while enabled in Microsoft 365 Copilot Chat, plus Not configured. The Anthropic, OpenAI and flex routing settings offer the choices described above, and flex routing can also be returned to the Microsoft default; these are changed one at a time, not in bulk. Refetches the list so the updated state is reflected.</td><td>true</td></tr></tbody></table>

{% include "../../../.gitbook/includes/feature-request.md" %}
