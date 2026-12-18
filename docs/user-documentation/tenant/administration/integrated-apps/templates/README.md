# Integrated App Templates

An integrated app template describes one app and who gets it, so the same app can be deployed to many tenants or kept deployed with a baseline. The app is either an app from the Microsoft 365 app catalog or a custom app package (.zip) your organisation built, such as a Teams app for a ticketing system.

## Add or edit a template

**Add Template** opens a panel to create a template, and **Edit Template** opens the same panel for an existing one.

| Field             | Description                                                                                                                                                                                                                  |
| ----------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Template name     | The name shown in the template list and, for custom apps, in the **Deploy Integrated App** baseline's app picker.                                                                                                                                                                 |
| Description       | Optional notes.                                                                                                                                                                                                              |
| App               | **An app from the Microsoft 365 app catalog**: search the catalogue by name and pick the app. The search reads the catalogue of the tenant selected at the top of CIPP, so select a single tenant first; the saved template still deploys to any tenant. **A custom app package (.zip) or Outlook add-in manifest (.xml)**: upload the Teams / Microsoft 365 app package (a .zip holding `manifest.json` and the two icons), or an Outlook add-in manifest. Outlook add-ins from a manifest file are installed through Exchange Online and are always on. Exchange cannot target groups, so for specific groups the add-in goes to each group's members who have their own mailbox (shared mailboxes and members of nested groups are left out, up to 1,000 people), and **No one** makes it available for everyone to turn on themselves; add-ins that use single sign-on cannot be installed this way, because Microsoft only accepts those from an admin of the customer tenant. |
| Deploy the app to | **Everyone**, **Specific groups (matched by name)**, or **No one: only make it available to install**.                                                                                                                |
| Group names       | The groups to deploy to. Groups are matched by display name in each tenant; a tenant without one of the groups reports an error and the app is not deployed there.                                                           |

To update a custom app, edit its template and upload a package with a higher `version` in `manifest.json`. Tenants that have the app get the new version the next time the template is deployed or the **Deploy Integrated App** baseline runs.

## Table Details

| Column            | Description                                                            |
| ----------------- | ---------------------------------------------------------------------- |
| Display Name      | The template's name.                                                   |
| App Kind          | Store (a catalogue app) or Custom (an uploaded package).                 |
| App Title         | The app the template deploys.                                          |
| Version           | For a custom app, the version in the uploaded package.                 |
| Assignment Type   | Everyone, Groups, or None (the app is only made available to install). |
| Assignment Groups | The group names the app is deployed to when Assignment Type is Groups. |

## Table Actions

<table><thead><tr><th>Action</th><th>Description</th><th data-type="checkbox">Bulk Action Available</th></tr></thead><tbody><tr><td>Edit Template</td><td>Opens the template in a panel to change it, or to upload a newer version of a custom app package.</td><td>false</td></tr><tr><td>Deploy Template</td><td>Deploys the app to the tenants you pick, after confirmation. Each tenant reports its own result. Only tenants within your CIPP role's tenant scope are deployed to; any others you pick are skipped.</td><td>true</td></tr><tr><td>Delete Template</td><td>Deletes the template, after a confirmation prompt. Apps already deployed from it stay deployed.</td><td>true</td></tr><tr><td>More Info</td><td>Opens the Extended Info flyout with the full details for the selected row.</td><td>false</td></tr></tbody></table>

## Keeping apps deployed with baselines

Three baselines use integrated apps:

* **Deploy Integrated App** keeps one app deployed to all users or to the groups you name (one instance per app). Its app picker lists the custom apps uploaded here and searches the Microsoft 365 app catalog of the tenant selected at the top of CIPP. A custom app is updated in each tenant when you upload a newer package here.
* **Block Integrated Apps** keeps the catalogue apps you choose blocked.
* **Integrated Apps Org Settings** enforces whether users can install Microsoft, third-party and custom apps.

An Outlook add-in that was deployed from the Microsoft 365 admin center counts as installed, so CIPP does not install it a second time. CIPP reports a difference in its version or in who it is installed for, but does not change it: update the add-in in the Microsoft 365 admin center.

{% include "../../../../../../.gitbook/includes/feature-request.md" %}
