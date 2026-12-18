# Credit Requests

Lists the requests users in the selected tenant have made for Copilot access or for more Copilot credits, so they can be approved or rejected without going into the Microsoft 365 admin center. Requests are kept for 90 days.

## Filters

| Filter   | Shows                                   |
| -------- | --------------------------------------- |
| Pending  | Requests still waiting for a decision.  |
| Approved | Requests that have been approved.       |
| Rejected | Requests that have been rejected.       |

## Table Details

| Column            | Description                                                      |
| ----------------- | ---------------------------------------------------------------- |
| Requested By      | The user who made the request.                                   |
| Service Id        | The Copilot service the request is for.                          |
| Request Type      | **First-time access** or **More credits**.                       |
| State             | Pending, approved, or rejected.                                  |
| Created Date Time | When the request was made.                                       |
| Decision By       | Who approved or rejected the request.                            |
| Expires           | When the request is removed.                                     |

## Table Actions

Approving and rejecting need the `Tenant.AI.ReadWrite` permission; without it the table has no actions.

| Action  | Description                                                                                           | Bulk Action Available |
| ------- | ----------------------------------------------------------------------------------------------------- | --------------------- |
| Approve | Approves the request. The user's spending policy still sets their limit. Greyed out unless the request is pending. | Yes |
| Reject  | Rejects the request. Greyed out unless the request is pending.                                        | Yes                   |

{% include "../../../../.gitbook/includes/feature-request.md" %}
