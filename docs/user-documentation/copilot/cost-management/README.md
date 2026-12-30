---
description: Cap, approve, and monitor Microsoft 365 Copilot credit spending
---

# Cost Management

Manages Microsoft 365 Copilot credit spending for the selected tenant. This tab holds the spending policies; users' requests are on the [Credit Requests](credit-requests.md) tab and credit use on the [Usage](usage.md) tab.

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
| Add Spending Policy | Creates a policy. Pay-as-you-go asks for the Azure subscription ID, resource group, and billing region to charge. Microsoft only accepts pay-as-you-go from a signed-in admin, so the tenant's GDAP relationship needs the Billing Administrator role to create a pay-as-you-go policy, and the AI Administrator or License Administrator role to add pay-as-you-go to an existing policy. |
| Edit Policy | Changes the name, limits, services, groups, billing, or alerts. Who the policy applies to, and the Azure subscription it charges, can't be changed. |
| Delete Policy | Deletes the policy. Policies can't be paused. |

## Standard

The **Set Copilot Spending Policy** standard keeps a spending policy at the limits, services, and alerts you set, for all users or for specific groups.

* **All users** uses the existing all-users policy when there is one, whatever its name.
* **Specific groups** uses the group policy with the name you set and also keeps its groups in step. Enter group display names separated by commas; a custom variable such as `%copilotgroup%` gives each tenant its own group.

Add the standard twice to cover Microsoft's recommended setup: an all-users policy with limits of 0, which blocks spend, and a group policy with the limits agreed for approved users. In report-only mode, the all-users standard then shows the tenants where someone, or Microsoft, has allowed spend for all users.

{% include "../../../../.gitbook/includes/feature-request.md" %}
