---
hidden: true
noIndex: true
---

# Agent Blueprints

The **Blueprints** tab lists the agent identity blueprints in your tenants. AI agent identities are created from a blueprint, and inherit its permissions. Use the tab to find blueprints with no sponsor, blueprints from another organization, credentials about to expire, and far-reaching permissions.

A single tenant shows live data. All Tenants and tenant groups show data collected nightly; select **Sync** to collect it now.

{% hint style="warning" %}
Needs the Microsoft Graph application permissions `AgentIdentityBlueprint.Read.All`, `AgentIdentityBlueprint.ReadWrite.All` and `AgentIdentityBlueprintPrincipal.ReadWrite.All`. After updating, apply them as described under New permissions to apply in [permissions.md](../cipp/settings/permissions.md "mention").
{% endhint %}

## Filters

| Filter                              | Shows                                                                                  |
| ----------------------------------- | -------------------------------------------------------------------------------------- |
| No sponsor                          | Blueprints with no sponsor.                                                            |
| From another tenant                 | Blueprints registered by another organization and added to this tenant.                |
| Disabled                            | Blueprints that are disabled.                                                          |
| Expired credentials                 | Blueprints with at least one expired secret or certificate.                            |
| Credentials expiring within 30 days | Blueprints whose next secret or certificate expires within 30 days, with none expired. |
| High impact permissions             | Blueprints granted at least one permission CIPP rates as high or critical impact.      |

## Table Details

| Column                   | Description                                                                                                                                  |
| ------------------------ | -------------------------------------------------------------------------------------------------------------------------------------------- |
| Display Name             | The blueprint's name.                                                                                                                        |
| Status                   | `Enabled`, `Disabled`, `Disabled by Microsoft`, or `Not in use` when the blueprint has no service principal in the tenant.                   |
| Published By             | `This tenant` when the blueprint is registered here. Otherwise the organization that published it.                                           |
| Agent Count              | The number of agent identities created from the blueprint in this tenant.                                                                    |
| Sponsors                 | The users or groups accountable for the blueprint, or `No sponsor`.                                                                          |
| Credential Status        | `Expired`, `Expires within 30 days`, `Valid`, `Federated only`, `None`, or `Managed by publisher` for a blueprint from another organization. |
| Credential End Date Time | When the next secret or certificate expires.                                                                                                 |
| Permission Risk          | `High impact`, `Standard`, or `No permissions`.                                                                                              |
| Last Sign In Date Time   | The latest sign-in of the blueprint or any of its agents. Needs Entra ID P1 and is empty until the sign-in data has been collected.          |

The Extended Info flyout adds owners, agents, every granted permission, what agents inherit, and each credential.

## Table Actions

<table><thead><tr><th>Action</th><th>Description</th><th data-type="checkbox">Bulk Action Available</th></tr></thead><tbody><tr><td>Manage Secrets and Certificates</td><td>Opens the blueprint's app registration, where you can add and remove secrets and remove certificates. Only for blueprints registered in the tenant.</td><td>false</td></tr><tr><td>Disable Blueprint</td><td>Disables the blueprint in the tenant. All of its agents stop being able to sign in.</td><td>true</td></tr><tr><td>Enable Blueprint</td><td>Enables the blueprint again.</td><td>true</td></tr><tr><td>Create Template from Blueprint</td><td>Opens a new template with the blueprint's name, description, sponsors, and the permissions its agents inherit. A sponsor in the tenant's default domain is saved as <code>name@%defaultdomain%</code>.</td><td>false</td></tr><tr><td>More Info</td><td>Opens the Extended Info flyout with the full details for the selected row.</td><td>false</td></tr></tbody></table>

{% include "../../../.gitbook/includes/feature-request.md" %}
