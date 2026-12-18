---
description: Cap, approve and monitor Microsoft 365 Copilot credit spending
hidden: true
noIndex: true
---

# Cost Management

Manages Microsoft 365 Copilot credit spending for the selected tenant: spending policies, users' credit requests, and credit usage.

## Spending Policies

| Column | Description |
| --- | --- |
| Display Name | The policy name. |
| Applies To | All users, or the members of selected security groups. |
| Status | New policies stay disabled until Microsoft finishes setting them up. A selected-groups policy turns on once a group is assigned. |
| Monthly Limit | Credits everyone the policy covers can use per calendar month (UTC). 0 blocks use. |
| Per-User Limit | Credits each user can use per month. |
| Governed Services | The Copilot services the policy covers, such as Cowork or Work IQ. |
| Assigned Groups | The groups a selected-groups policy applies to. |
| Billing Methods | Prepaid credits, pay-as-you-go, or both. |
| Alerts Enabled / Alert Thresholds / Recipients | Alert emails, sent at a percentage of the monthly limit or a number of credits, to at least one recipient. Alerts don't change the limits. |

| Action | Description |
| --- | --- |
| Add Spending Policy | Creates a policy. Pay-as-you-go asks for the Azure subscription ID, resource group and billing region to charge. |
| Edit Policy | Changes the name, limits, services, groups, billing or alerts. Who the policy applies to, and the Azure subscription it charges, can't be changed. |
| Delete Policy | Deletes the policy. Policies can't be paused. |

## Credit Requests

Users can ask for Copilot access or more credits. Requests are kept for 90 days.

| Action | Description |
| --- | --- |
| Approve | Approves the selected pending requests. The user's spending policy still sets their limit. |
| Reject | Rejects the selected pending requests. |

## Usage

* **Balance**: prepaid credits remaining and used, and pay-as-you-go credits used.
* **Credits used by funding source**: credits used in the chosen month from prepaid credits, pay-as-you-go, overage (used beyond prepaid credits and not billed) and non-billable use.
* **Credits used by service**, **by security group** and **by user**: credits used on the chosen day (UTC), for any of the last 30 days.
* **Check a user's Copilot credits**: whether the user can use each Copilot service, why not, and their used and remaining credits.

## Standard

The **Set Copilot Spending Policy** standard keeps an all-users policy at the limits, services and alerts you set. It uses the existing all-users policy when there is one.

{% include "../../../.gitbook/includes/feature-request.md" %}
