---
description: Limit how long JIT admin accounts last and set the rules for approving JIT Admin requests.
---

# JIT Admin Settings

Opened from the JIT Admin Settings card on the General tab of [Application Settings](README.md), this page caps how long a Just-In-Time admin account created through CIPP may remain active, which stops technicians from provisioning long-lived privileged accounts, and can require JIT Admin requests to be approved before they are carried out. Approval rules decide which tenants and roles need approval, which CIPP roles can approve, and how many approvals a request needs.

Everything on the page is saved together with **Save Settings**, which stays greyed out while any field is invalid.

## Maximum Duration

| Field                       | Description                                                                                                                                                                                             |
| --------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Maximum Duration (ISO 8601) | The longest duration a JIT admin account may be granted. Presets range from 1 hour to 30 days, and a custom ISO 8601 duration such as `PT6H` or `P21D` can be typed directly. Leave empty for no limit. |

The maximum duration applies to all tenants. Any attempt to create a JIT admin account exceeding it is rejected.

{% hint style="info" %}
Custom values must be valid ISO 8601 durations, so use forms such as `PT1H`, `P1D`, or `P28D`. An invalid value is flagged on the field and the page cannot be saved until it is corrected.
{% endhint %}

## Approval

| Field                                   | Description                                                                                                                                              |
| --------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Require approval for JIT Admin requests | Holds JIT Admin requests until they are approved, instead of carrying them out straight away. The approval rules appear below the switch when this is on. |

### Approval rules

Each rule is shown as **Rule 1**, **Rule 2**, and so on, in order. Select **Add Rule** to add another, the arrows to move a rule up or down, and the bin to remove one. When approval is on, at least one rule is needed, so the bin is greyed out while only one rule is left.

| Field                      | Description                                                                                                                                                                                                                                                                                                                                                                                                 |
| -------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Tenants that need approval | The tenants and tenant groups the rule applies to. Tenant groups are checked when each request is made, so a tenant added to a static group later is covered too; a dynamic group picks up a newly matching tenant at its next scheduled membership refresh. If a selected group is deleted, the rule applies to every tenant until the group is removed here. Leave empty to apply the rule in every tenant. |
| Roles that need approval   | The Entra ID directory roles the rule applies to. A request including any of them is covered by the rule. Leave empty to apply the rule to every request, including one that only adds groups.                                                                                                                                                                                                            |
| Approver roles             | The CIPP roles, built-in or custom, whose users can approve or reject requests covered by the rule. Required in every rule.                                                                                                                                                                                                                                                                                |
| Approvals required         | How many different approvers must approve a request before it is carried out. Defaults to 1, and cannot be less than 1.                                                                                                                                                                                                                                                                                    |

### How rules are matched

* A request that matches no rule goes ahead without approval.
* When a request matches more than one rule, the rule that needs the most approvals decides who can approve it and how many approvals it needs.
* If two matching rules need the same number of approvals, the one higher in the list is used, so the order of rules only matters for ties.

For example, one rule can require two approvals from a security role for Global Administrator in a compliance tenant group, while a second rule requires one approval from a helpdesk role for every other request. A Global Administrator request in the compliance group matches both, and the first rule wins because it needs more approvals.

If approval was set up before rules were added, that setup appears as **Rule 1** and keeps working without any change.

Changing, reordering, or removing rules, or switching approval off, only affects new requests. A request already waiting keeps the approvers and number of approvals it was submitted with.

### What approvers and requesters see

When approval is on, a request is never approved by the person who submitted it, and a single rejection ends it. Each approver gets an email about a new request, and the requester gets one with the decision. Every event also goes to the [notifications.md](notifications.md "mention") settings, and on the new CIPP infrastructure approvers also get a push on any device they have registered. Requests are approved and rejected on the [requests.md](../../identity/administration/jit-admin/requests.md "mention") tab of JIT Admin, which describes the whole flow.

{% hint style="warning" %}
If the technicians who request JIT Admin access also hold an approver role, they can approve each other's requests, though never their own. Choose approver roles held by the people who should sign off on elevated access.
{% endhint %}

{% include "../../../../.gitbook/includes/feature-request.md" %}
