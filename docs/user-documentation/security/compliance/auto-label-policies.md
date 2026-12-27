---
description: List, simulate, turn on and delete Purview auto-labeling policies
hidden: true
noIndex: true
---

# Auto-labeling Policies

An auto-labeling policy tells Microsoft Purview to apply a sensitivity label to files and email by itself, when their content matches the policy's rules (for example, a credit card number or a social security number). This page lists every auto-labeling policy in the selected tenant, so you can see which label each one applies, where it works, whether it is running, and what its rules look for.

Auto-labeling needs a licence that includes it: Microsoft 365 E5, Microsoft 365 E5 Compliance, Microsoft 365 E5 Information Protection and Governance, Office 365 E5 or the Microsoft Purview Suite. A tenant without one gets a message saying so instead of a table.

## Table Details

| Column | Description |
| ------ | ----------- |
| Name | The policy name. |
| Label | The label the policy applies. A sublabel is shown under its parent, such as `Confidential / Finance`. |
| Status | `Simulation`, `On`, `Off` or `Being deleted` (a deleted policy stays visible for a few minutes). |
| Simulation Status | `Simulation finished`, `Simulation running or not started`, or `Simulation could not start`. Microsoft can report a finished simulation up to 20 minutes late. |
| Exchange, SharePoint, OneDrive | Where the policy works: `All`, `All except 2`, a count such as `3 sites` or `2 accounts`, or `Not included`. |
| Rules Summary | The number of rules and the workloads they cover, such as `8 rules (SharePoint, OneDrive)`, or `No rules`. |

The Extended Info flyout adds:

| Field | Meaning |
| ----- | ------- |
| Comment | The policy's description. |
| Priority | The policy's place in the tenant's list. `0` is applied first. This page shows the priority and never changes it. |
| Simulation Completed, Last Simulation Completion Date, Items Matched In Simulation | The result of the last simulation. The completion date is filled in for SharePoint and OneDrive only, and the matched items are shown once the simulation has finished. |
| Adaptive Scopes, Sender Filters, Administrative Units | Shown only when the policy uses them. Sender filters limit an Exchange policy to or away from certain senders, and, for OneDrive, to or away from items shared by certain people (`Only items shared by`, `Not items shared by members of` and so on). A OneDrive policy with such a filter reads `All (only items shared by certain people)`. |
| Replaces Existing Labels | What the policy does to a label that is already on the content. See below. |
| Rule Count, Rules In Words | Each rule with the workload it covers, whether it is turned off, and its conditions in plain words. |

### Rules in words

Each rule lists what it looks for, for example `Contains any of: Credit Card Number (High confidence), U.S. Social Security Number (SSN) (Medium confidence)`. An instance count is shown only when it is not the default of one or more, such as `5 or more instances` or `1 to 3 instances`. A trainable classifier is named as such, for example `Healthcare (trainable classifier)`. Conditions that must all hold, any one of which may hold, or that must not hold, are shown as `All of these:`, `Any of these:` and `Except:` with their members indented beneath. Any other condition is shown by Microsoft's name for it and its value, such as `ContentExtensionMatchesWords: draft`.

### Replaces Existing Labels

Microsoft always replaces a lower-priority label that auto-labeling applied earlier. The setting decides whether the policy also replaces labels that people chose:

| Shown | Meaning |
| ----- | ------- |
| Replaces only lower-priority labels applied automatically | Labels people chose are never replaced. |
| Replaces lower-priority labels on email, including ones people chose | The policy's "Emails only" setting. |
| Replaces lower-priority labels everywhere, including ones people chose | The policy's "All locations" setting: Exchange, SharePoint and OneDrive. |

## Table Actions

<table><thead><tr><th>Action</th><th>Description</th><th data-type="checkbox">Bulk Action Available</th></tr></thead><tbody><tr><td>Create template based on policy</td><td>Saves the policy as an <a href="auto-label-policy-templates.md">auto-labeling policy template</a>, which is listed on the Templates tab. Not offered for a policy that is being deleted.</td><td>true</td></tr><tr><td>Turn on</td><td>Offered only for a policy in simulation whose simulation has finished (its Simulation Status reads `Simulation finished`). Review the simulation results in Purview first: once on, files that match the rules get the label from then on, and mail is labelled as it is sent when the policy includes Exchange. Like the Purview portal, CIPP does not turn on a policy until Microsoft reports its simulation as finished.</td><td>false</td></tr><tr><td>Return to simulation</td><td>Offered for a policy that is on or off. The policy stops labelling and a new simulation starts. The policy can be turned on again once that simulation has finished. Labels already applied stay.</td><td>true</td></tr><tr><td>Start simulation</td><td>Offered for a policy in simulation. Starts a new simulation, which labels nothing and replaces the results of the last one. Use it after changing a policy, or when a simulation could not start.</td><td>true</td></tr><tr><td>Turn off</td><td>Offered for a policy that is on or in simulation. Labels already applied stay on content.</td><td>true</td></tr><tr><td>Delete Policy</td><td>Permanently removes the selected policy and its rules. It shows as being deleted for a few minutes. Labels already applied stay on files.</td><td>true</td></tr><tr><td>More Info</td><td>Opens the Extended Info flyout with the full details for the selected row.</td><td>false</td></tr></tbody></table>

## Starting a simulation

**Start simulation** asks Microsoft to run the policy against the content it covers without labelling anything. A small tenant finishes in minutes and a large one can take up to a day. When it reads `Simulation finished`, Extended Info shows how many items matched; review the items themselves in Purview before you turn the policy on.

Starting a simulation needs a permission that CIPP adds to each tenant with its regular permission refresh. If CIPP says that the permission is missing, run a CPV refresh for the tenant and try again.

Microsoft sometimes accepts a start and then fails to run it. The Simulation Status then reads `Simulation could not start` within about 20 minutes: use **Start simulation** again.

## Deploying a template to tenants

A template saved from a policy (or written by hand) is deployed from the Templates tab with **Deploy Auto-labeling Policy**. A deploy creates a missing policy in simulation. On an existing policy it adds what the template names and is missing, and replaces the condition of a rule the template names when it differs. It does not turn a policy on. When a policy is in simulation after a change, the deploy starts a new simulation. The deploy runs in the background with a queue entry; each tenant's result, and each write, is in the logbook. See [Auto-labeling Policy Templates](auto-label-policy-templates.md#deploying-a-template).

## Before you turn a policy on

Auto-labeling for SharePoint and OneDrive needs sensitivity labels to be turned on for SharePoint and OneDrive in the tenant. Check that before you turn on a policy that covers them.

PDF files need a second setting: Microsoft skips every PDF until "Sensitivity labels for PDF files" is on, in the "Enable sensitivity labels for files in SharePoint and OneDrive" standard or in Purview. Signed and password-protected PDFs cannot be labelled either way.

An email-only policy can be turned on at once, because Microsoft reports its simulation as finished as soon as the policy exists. Review its rules first: from then on, matching mail is labelled as it is sent.

{% include "../../../../.gitbook/includes/feature-request.md" %}
