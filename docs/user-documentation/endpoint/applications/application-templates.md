# Application Templates

Application Templates holds reusable bundles of application deployments. A template can contain one application or many, each with its configuration and assignment already set, so the same set of software can be pushed to any tenant without rebuilding it each time. Templates are stored in CIPP rather than in a tenant, so the list is the same whichever tenant is selected.

{% hint style="info" %}
Templates cover the eight types offered in the drawer: MSP Vendor App, Store App, Chocolatey App, Microsoft Office, Microsoft Edge, Custom Application, Win32 App and macOS Package. An application that already exists in a tenant cannot be copied into a template, because its installer stays inside Intune. Upload the installer to a Win32 App or macOS Package entry here instead.
{% endhint %}

## Action Buttons

<details>

<summary>Create Template</summary>

Opens a drawer for building a template. Give it a **Template Name** and an optional **Description**, then add applications to it one at a time.

For each application, choose a type under **Select Application Type** and complete the same fields the Application Deployment drawer asks for, described on [list.md](list.md "mention"). Set the assignment for that application, then select **Add App to Template**. The application appears in the list at the top of the drawer, where it can be edited or removed, and the type selector resets so the next one can be added. The save button is disabled until at least one application has been added, and shows how many the template currently holds.

There are some differences from the deployment drawer worth knowing:

* MSP Vendor App entries ask for the vendor's keys, URLs and IDs directly rather than once per tenant. Enter a literal value where it is the same everywhere, or reference a CIPP custom variable such as `%DattoSiteID%` where it differs. Typing `%` opens a browser of the available variables. Variables are resolved per tenant at deployment, so the value only needs defining once per tenant.
* The assignment is saved into the template itself, and can be overridden per deployment later.
* A Custom Application's **Install as System** and **Disable Restart** switches are also applied when the template is deployed by the Intune application template standard or baseline.
* For an MSP Vendor App, Store App, Chocolatey App, Custom Application, or Win32 App assigned to All Devices or a custom group, **Also make available to all users in Company Portal, so they can reinstall it themselves** adds a second assignment that makes the application Available for enrolled devices to All Users. It stays installed where it is required, and users can reinstall it from Company Portal without waiting for a sync. In Intune the application then shows the required assignment and an Available assignment to All Users; exclude groups apply to both. The switch is hidden for All Users assignments, which cannot also be Available, and for applications marked for uninstallation.
* A Microsoft Office entry offers only the languages Microsoft 365 Apps can be deployed in. A template saved earlier with a regional language that Office does not support, such as English (United Kingdom), deploys with the supported version of the same language instead, such as English (`en-US`), and a language with no close match is left out.
* A Win32 App takes an `.exe` or `.msi` installer, or a package already made with the Microsoft Win32 Content Prep Tool (`.intunewin`), up to 4 GB. CIPP prepares an `.exe` or `.msi` for Intune after it uploads. Fill in the rest of the application while that runs: **Add App to Template** becomes available once the installer is ready. For an `.msi`, the publisher, version, install and uninstall commands and the detection rule are filled in from the installer.
* A macOS Package takes a `.pkg` or `.dmg` file, up to 4 GB.
* Deploying a Win32 App or macOS Package to a tenant that already has it updates the existing application. A changed setting, such as the detection rule, version or install command, is applied without uploading the installer again. A new installer updates the application or, for a Win32 App set to supersede, creates a new application that replaces the old one. A changed install command only runs on devices where the application is not yet detected.
* Uploads are kept in CIPP storage, which is limited on CyberDrain-hosted instances. To store more, connect your own storage account under [App Package Storage](../../cipp/settings/README.md#app-package-storage). The bar above the templates list shows how much storage is in use, and the **Package Size** column shows how much each template's packages take up.
* To retrieve an installer later, open the template with **Edit Template** and select the download button next to the application (or on the uploaded package banner while editing it). Win32 packages download as a `.zip` containing the installer and any companion files; macOS packages download as their original `.pkg` or `.dmg`. The download link stays valid for at least an hour.
* Uploaded files that no template uses, such as those from a template that was never saved, are deleted after a day.

After saving, the drawer stays open so a variation can be adjusted and saved as a second template.

</details>

## Table Details

| Column       | Description                                                                                                                                                                                                                                                                         |
| ------------ | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Display Name | The name given to the template when it was created or last edited.                                                                                                                                                                                                                  |
| Description  | The description given to the template, where one was supplied.                                                                                                                                                                                                                      |
| App Count    | How many applications the template bundles.                                                                                                                                                                                                                                         |
| App Types    | The application types the template contains, listed once each. These appear as their internal values: `mspApp`, `StoreApp`, `chocolateyApp`, `officeApp`, `edgeApp`, `win32ScriptApp`, `win32PackageApp` and `macOSPackageApp`, corresponding to MSP Vendor App, Store App, Chocolatey App, Microsoft Office, Microsoft Edge, Custom Application, Win32 App and macOS Package. |
| App Names    | The names of the applications in the template.                                                                                                                                                                                                                                      |

## Table Actions

<table><thead><tr><th>Action</th><th>Description</th><th data-type="checkbox">Bulk Action Available</th></tr></thead><tbody><tr><td>Edit Template</td><td>Reopens the template in the drawer so its details, applications and assignments can be changed. Selecting several rows opens the drawer for one of them rather than editing them together.</td><td>true</td></tr><tr><td>Save to GitHub</td><td>Uploads the template to one of your GitHub repositories, prompting for the repository and a commit message. Only repositories you have write access to are offered, from those configured in community-repos. Hidden unless the GitHub integration is enabled.</td><td>true</td></tr><tr><td>Deploy Template</td><td>Deploys every application in the template to the tenants you select, optionally overriding the assignment saved in the template. The deployments are added to the queue rather than created immediately.</td><td>true</td></tr><tr><td>Delete Template</td><td>Permanently deletes the template from CIPP. Applications already deployed from it are unaffected.</td><td>true</td></tr><tr><td>More Info</td><td>Opens the Extended Info flyout with the full details for the selected row.</td><td>false</td></tr></tbody></table>

{% hint style="info" %}
**Deploy Template** offers an **Override Assignment (optional)** choice. Leaving it on **Keep template assignment** uses whatever each application was given when the template was built. Choosing anything else applies that assignment to every application in the template for this deployment only and does not change the template.
{% endhint %}

{% hint style="warning" %}
Deployed templates go into the queue alongside anything added from the Applications page, so nothing reaches Intune until the queue is processed. Use **Run Queue now** on the [queue.md](queue.md "mention") page if you would rather not wait for the scheduled run.
{% endhint %}

### Keeping templates deployed with a baseline

To keep a template deployed, add the **Deploy Intune Application Template** standard to a [baseline](../../tenant/baselines/template.md "mention"). Each copy of the standard deploys one template, so add it once per template with the **Add another** button on its row. A tenant covered by several baselines gets the templates from all of them, and a template picked in more than one baseline is deployed once. Baselines saved when the standard took several templates at once keep working: each of their templates now shows as its own copy of the standard.

{% include "../../../../.gitbook/includes/feature-request.md" %}
