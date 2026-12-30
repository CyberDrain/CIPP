# Blocked Apps

The **Blocked Apps** tab of [Integrated Apps](./ "mention") lists the catalogue apps blocked in the selected tenant. No one in the organisation can install or use a blocked app.

## Action Buttons

**Block app** opens a panel to search the tenant's Microsoft 365 app catalog by name and block an app. Any deployment of it stops working. To keep apps blocked across tenants, use the **Block Integrated Apps** baseline described on [Integrated App Templates](templates/ "mention").

## Table Details

| Column            | Description                                                             |
| ----------------- | ----------------------------------------------------------------------- |
| Title             | The app's name.                                                         |
| Host Products     | Where the app appears: Teams, Outlook, the Microsoft 365 app, and so on. |
| App Type          | FirstParty (Microsoft) or ThirdParty (catalogue app).                     |
| App Block Status  | The app's block state in the tenant.                                    |
| Developer Name    | The app's publisher.                                                    |

## Table Actions

<table><thead><tr><th>Action</th><th>Description</th><th data-type="checkbox">Bulk Action Available</th></tr></thead><tbody><tr><td>Unblock</td><td>Unblocks the app. Users who could install it before it was blocked can install it again.</td><td>true</td></tr><tr><td>More Info</td><td>Opens the Extended Info flyout with the full details for the selected row.</td><td>false</td></tr></tbody></table>

{% include "../../../../../.gitbook/includes/feature-request.md" %}
