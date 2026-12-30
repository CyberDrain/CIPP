# Integrated Apps

Integrated Apps is the CIPP view of **Settings > Integrated apps** in the Microsoft 365 admin center for the selected tenant. It manages the apps that show in Teams, Outlook and the Microsoft 365 app: apps from the Microsoft 365 app catalog and custom apps your organisation uploaded. It needs a single tenant selected.

The page has three tabs: **Deployed Apps** (this page), [blocked.md](blocked.md "mention") and [Templates](templates/ "mention"). To deploy the same app to many tenants, or to keep it deployed with a baseline, use an integrated app template.

## Add app

**Add app** opens a panel to install an app in this tenant. Choose where the app comes from:

* **An app from the Microsoft 365 app catalog**: type at least two letters of the app's name to search the tenant's catalogue and pick the app. Then choose **Install it for people** to deploy it, or **Let people install it themselves** to set who can install it from the store (admins always can), and pick everyone or specific users and groups.
* **An integrated app template**: pick a saved template. The app goes to the people the template names.
* **A custom app package (.zip) or Outlook add-in manifest (.xml)**: upload the file and pick everyone or specific users and groups. An Outlook add-in (.xml) is installed through Exchange Online, which only takes user mailboxes, so for those you pick everyone or specific mailboxes. The file is not saved: to update the app later or deploy it to other tenants, save it as an [integrated app template](templates/ "mention") instead.

## Organisation app settings

The card at the top shows the tenant's default app settings: whether users can install Microsoft apps, third-party apps and custom apps, and whether third-party apps are limited to Microsoft certified apps. Admins can always install apps. To enforce these settings across tenants, add the **Integrated Apps Org Settings** baseline.

## Table Details

| Column                   | Description                                                             |
| ------------------------ | ----------------------------------------------------------------------- |
| Title                    | The app's name.                                                         |
| Host Products            | Where the app appears: Teams, Outlook, the Microsoft 365 app and so on. |
| App Type                 | FirstParty (Microsoft), ThirdParty (catalogue app) or LOB (a custom app). |
| Deployment Status        | Whether the deployment finished.                                        |
| User Assignment Category | Who the app is installed for: Everyone, SpecificUsers, or NoOne (the app is in the tenant but installed for no one; people who are allowed to can install it themselves). |
| Current Version          | The deployed version.                                                   |
| Developer Name           | The app's publisher.                                                    |

Some Microsoft apps, such as Planner, Bookings, and Org Explorer, come with the Microsoft 365 licence. The licence decides who has them, and neither CIPP nor the Microsoft 365 admin center can change that, so their actions are greyed out.

## Table Actions

<table><thead><tr><th>Action</th><th>Description</th><th data-type="checkbox">Bulk Action Available</th></tr></thead><tbody><tr><td>Change who has the app</td><td>Deploys the app again to everyone, or to the users and groups you pick. For an Outlook add-in installed through Exchange you pick everyone or specific user mailboxes: Exchange doesn't accept groups or shared mailboxes. Greyed out for apps that come with the Microsoft 365 licence, and for Outlook add-ins uploaded as an XML manifest in the admin center.</td><td>true</td></tr><tr><td>Save as template</td><td>Saves a catalogue app as an integrated app template that deploys it to everyone. Greyed out for custom apps, Outlook add-ins, and apps that come with the Microsoft 365 licence. Custom apps are templated from the template page instead, by uploading their package.</td><td>true</td></tr><tr><td>Remove</td><td>Removes the app from everyone it was deployed to, after a confirmation prompt. Its data and the consents granted to it are removed and cannot be recovered. Greyed out for apps that come with the Microsoft 365 licence.</td><td>true</td></tr><tr><td>More Info</td><td>Opens the Extended Info flyout with the full details for the selected row.</td><td>false</td></tr></tbody></table>

Changes take a minute or so to show in the tenant. Changing apps needs the Tenant.IntegratedApps.ReadWrite permission. Viewing them needs Tenant.IntegratedApps.Read.

Outlook add-ins come in two kinds. Add-ins installed through Exchange (from an Outlook add-in template) are listed with the other apps; you can change who has them or remove them here. Add-ins someone uploaded as an XML manifest in the admin center are only listed for direct tenants: Microsoft hides them from partner (GDAP) connections and only lets a partner remove them (**Change who has the app** is greyed out for them). For GDAP tenants, install Outlook add-ins with **Add app** or a template instead. The settings card says when this applies.

Microsoft treats an app with a bot or message extension as an agent. Deploying, blocking or removing an agent needs the **AI Administrator** role in the tenant, so add it to your GDAP relationship and map it to CIPP's group before managing these apps. Without it, Microsoft rejects the change and CIPP shows why.

{% include "../../../../../.gitbook/includes/feature-request.md" %}
