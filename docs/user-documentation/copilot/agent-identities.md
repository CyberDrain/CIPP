---
hidden: true
noIndex: true
---

# Agent Identities

This page lists the Microsoft Entra Agent ID agent identities in the selected tenant, with the blueprint each was created from, its sponsors and owners, when it last signed in, and whether it meets the tenant's agent lifecycle policy. Use it to find agents that nobody is accountable for, that have gone idle, or that are about to be disabled by a policy, and to disable, enable, sponsor, or attest them.

Select a single tenant to use this page.

{% hint style="warning" %}
This page needs three Microsoft Graph application permissions on CIPP-SAM that earlier versions of CIPP did not request: `AgentIdentity.ReadWrite.All`, `AgentIdentityBlueprint.Read.All`, and `LifecyclePolicies-AgentId.Read.All`. After updating, apply the new permissions and refresh your tenants as described under New permissions to apply in [permissions.md](../cipp/settings/permissions.md "mention"). Until the permissions have been applied to a tenant, the list, some of its details, or the actions may be unavailable for it.
{% endhint %}

{% hint style="info" %}
The sign-in columns come from the tenant's cached service principal sign-in activity, which needs Entra ID P1. **Activity** reads `No sign-in data` until that data has been collected for the tenant.
{% endhint %}

## Agent lifecycle policies

A card above the table shows the tenant's agent lifecycle policies from Entra ID Governance, so you can see what will disable or delete the tenant's agents. Each policy is listed on one line with:

* Its name, and whether it is **On** or **Off**.
* A **Microsoft default** label when it is Microsoft's system default policy.
* Its rules: the number of days of inactivity allowed, how often the agent has to be attested, and whether a sponsor is required. A rule's own grace period is shown where it has one, and a rule that is switched off is marked `(off)`.
* The policy's grace period in days.
* What happens to an agent that stays non-compliant: `Disable`, `Delete`, or disable followed by deletion after a number of days.
* The number of days after non-compliance at which notifications are sent.

When the tenant has no agent lifecycle policies, the card instead states that agents are not disabled automatically.

## Filters

| Filter         | Shows                                                                          |
| -------------- | ------------------------------------------------------------------------------ |
| Disabled       | Shows only agents that are disabled.                                           |
| No sponsor     | Shows only agents that have no sponsor.                                        |
| Non-compliant  | Shows only agents with at least one compliance issue under a lifecycle policy. |
| Never attested | Shows only agents governed by a lifecycle policy that have never been attested. |
| Idle 60+ days  | Shows only agents that have been inactive for 60 days or more.                 |

## Table Details

| Column                     | Description                                                                                                                                                                                                                                                              |
| -------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| Display Name               | The agent identity's display name.                                                                                                                                                                                                                                       |
| Status                     | `Enabled` or `Disabled`. A disabled agent cannot get tokens.                                                                                                                                                                                                             |
| Blueprint                  | The name of the agent identity blueprint the agent was created from. Shows the blueprint's ID when its name could not be read.                                                                                                                                            |
| Sponsors                   | The users or groups accountable for the agent. Reads `No sponsor` when there are none, and `Unknown` when the sponsors could not be read.                                                                                                                                 |
| Owners                     | The owners of the agent identity.                                                                                                                                                                                                                                        |
| Last Sign In Date Time     | The agent's last recorded sign-in. Reads `Never` both when the agent has not signed in and when the sign-in data has not been collected, so use **Activity** to tell the two apart. |
| Days Inactive              | The number of days between the agent's last sign-in and the time the sign-in data was collected. For an agent that has never signed in, the days are counted from when it was created. Reads `No data` when the sign-in data has not been collected. |
| Activity                   | `Active`, `Idle 60+ days` when Days Inactive is 60 or more, `No sign-in yet` for an agent with no recorded sign-in that was created less than 60 days before the data was collected, or `No sign-in data` when the sign-in data has not been collected for the tenant.    |
| Compliance State           | `Compliant` when a lifecycle policy governs the agent and it has no compliance issues, `Non-compliant` when it has at least one, `Not governed` when no enabled policy applies to the agent, or `Unknown` when the agent's lifecycle details could not be read.           |
| Last Attestation Date Time | When someone last attested that the agent is still needed.                                                                                                                                                                                                               |
| Governing Policy           | The lifecycle policy that applies to the agent.                                                                                                                                                                                                                          |
| Created Date Time          | When the agent identity was created.                                                                                                                                                                                                                                     |

## Table Actions

The actions other than More Info are only offered to CIPP roles that can make changes in this area. When several agents are selected, **Disable Agent** is only available if all of them are enabled, and **Enable Agent** only if all of them are disabled.

<table><thead><tr><th>Action</th><th>Description</th><th data-type="checkbox">Bulk Action Available</th></tr></thead><tbody><tr><td>Disable Agent</td><td>Greyed out on an agent that is already disabled. Disables the agent identity, so it can no longer get tokens until it is enabled again.</td><td>true</td></tr><tr><td>Enable Agent</td><td>Greyed out on an agent that is already enabled. Enables the agent identity again.</td><td>true</td></tr><tr><td>Assign Sponsors</td><td>Adds one or more users or groups as sponsors of the agent. Sponsors are accountable for the agent and get its lifecycle notices. Select at least one user or group under <strong>Users or groups</strong>. Turn on <strong>Replace existing sponsors</strong> to also remove every sponsor that is not in your selection. The existing sponsors are only removed once all of the new ones have been added, so the agent is never left without a sponsor.</td><td>true</td></tr><tr><td>Attest Agent</td><td>Confirms that the agent is still needed, which resets its attestation clock under the lifecycle policy.</td><td>true</td></tr><tr><td>More Info</td><td>Opens the Extended Info flyout with the full details for the selected row.</td><td>false</td></tr></tbody></table>

The flyout adds the agent's ID and App Id, the Disabled By Microsoft Status, the Agent Identity Blueprint Id, the Created By App Id, the Compliance Issues reported against the lifecycle policy, and the Attestation state: `Attested`, `Never attested`, `Not governed`, or `Unknown`.

{% include "../../../.gitbook/includes/feature-request.md" %}
