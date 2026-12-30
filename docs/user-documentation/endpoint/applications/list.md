# Applications

Applications lists the applications available for deployment through Intune for the selected tenant, along with how each one is currently assigned and excluded. From here you can deploy new applications, change assignments, save an application as a reusable template, or remove an application from the tenant. The list covers line-of-business and managed applications, plus any other application that already has an assignment, so it will not show every item in the Intune catalogue.

## Action Buttons

<details>

<summary>Add Application</summary>

Opens the Application Deployment drawer. Pick an application type, select one or more tenants, complete the type-specific fields, then choose how the application should be assigned and select **Deploy Application**. Deployments are queued rather than applied immediately, so progress is tracked on the Application Queue page.

**MSP Vendor App**

Deploys an RMM or security agent installer as a Win32 application. Choose the tool under **Select MSP Tool** and the form then asks only for that vendor's details. Two fields are common to all of them:

| Field                           | Description                                           |
| ------------------------------- | ----------------------------------------------------- |
| Select MSP Tool                 | The vendor agent to deploy.                           |
| Intune Application Display Name | The name the application will appear under in Intune. |

Site-level fields repeat once for every tenant you selected, labelled with that tenant's name, so one deployment can carry a different identifier for each customer.

**Datto RMM**

| Field      | Description                                                                                                   |
| ---------- | ------------------------------------------------------------------------------------------------------------- |
| Server URL | The platform URL for your Datto instance, including `https://`, for example `https://pinotage.rmm.datto.com`. |
| Datto ID   | Per tenant. The Datto site identifier for that customer.                                                      |

**Syncro RMM**

| Field      | Description                                                                           |
| ---------- | ------------------------------------------------------------------------------------- |
| Client URL | Per tenant. The full download URL of the agent installer for that customer's account. |

**Huntress**

| Field            | Description                                                                 |
| ---------------- | --------------------------------------------------------------------------- |
| Account Key      | Your Huntress MSP account key, shared across all tenants in the deployment. |
| Organization Key | Per tenant. The organisation identifier for that customer.                  |

Huntress explains how to choose organisation keys in its [support article on account and organisation keys](https://support.huntress.io/hc/en-us/articles/4404012734227-Using-Account-Keys-Organization-Keys-and-Agent-Tags).

{% hint style="warning" %}
As of version 11.0.0, CIPP deploys Huntress with Huntress's current install script. Earlier deployments can fail on newer Huntress agents, which Autopilot's Enrollment Status Page reports as `Apps (0x80070001)`. A tenant that already has the Huntress app keeps the install it was deployed with, so remove that app from the tenant and deploy Huntress again from CIPP to pick up the fix.
{% endhint %}

**CW Automate**

| Field                             | Description                                                          |
| --------------------------------- | -------------------------------------------------------------------- |
| Automate Server (including HTTPS) | The FQDN of your Automate server, including `https://`.              |
| Installer Token                   | Per tenant. A generated agent installer token.                       |
| Location ID                       | Per tenant. The Automate location the agent should register against. |

Installer tokens are generated on the Automate server. This [community script](https://forums.mspgeek.org/files/file/50-generate-agent-installertoken/) covers one way of producing them.

**CW Command**

ConnectWise RMM, previously known as Command and before that Continuum.

| Field      | Description                                                                        |
| ---------- | ---------------------------------------------------------------------------------- |
| Client URL | Per tenant. The full download URL of the agent installer for that customer's site. |

**NinjaOne**

| Field           | Description                                                                                                                                                                            |
| --------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Installer Token | Per tenant. The token for the customer organisation and location, from a generic installer in NinjaOne. Accepts a CIPP custom variable such as `%NinjaOneToken%` (type `%` to browse). |

CIPP packages NinjaOne's generic installer and passes the token at install time, so one package serves every organisation. The install is skipped on devices that already run the NinjaOne agent. The tokens are generated as described in NinjaOne's [quick deployment guide](https://www.ninjaone.com/docs/new-to-ninjaone/getting-started/best-practice-guides/quick-deployment-guide/): the **Agent Installers** list that shows them only appears once **Installer Management** is enabled under Administration > General > Settings > Agent installer.

{% hint style="info" %}
Datto RMM, CW Automate, CW Command and NinjaOne are community contributions and are not covered by a vendor sponsorship. CIPP shows a notice to this effect when one of them is selected, and support for these is through the Discord community rather than the vendor.
{% endhint %}

{% hint style="warning" %}
ImmyBot was removed from the list of deployable applications. See the [ImmyBot documentation](https://www.immy.bot/documentation/) for supported deployment methods.
{% endhint %}

**Store App**

Deploys an application from the Microsoft Store using its WinGet package identifier. Enter a term under **Search Packages** and select **Search** to populate the **Select Package** list, which fills in the identifier, name and description for you. You can also skip the search and type the package details in directly.

| Field                     | Description                                                                                                    |
| ------------------------- | -------------------------------------------------------------------------------------------------------------- |
| Search Packages           | A term to search the Store catalogue with.                                                                     |
| Select Package            | The matching package to use, which populates the three fields below.                                           |
| WinGet Package Identifier | The package identifier to install, for example `Mozilla.Firefox`.                                              |
| Application Name          | The name the application will appear under in Intune.                                                          |
| Description               | Optional text shown in Intune and the Company Portal.                                                          |
| Install as system         | Installs under the SYSTEM account rather than as the signed-in user. Enabled by default.                       |
| Mark for Uninstallation   | Deploys the application with an uninstall intent, so it is removed from targeted devices instead of installed. |

**Chocolatey App**

Deploys an application through the [Chocolatey](https://chocolatey.org/) package manager. Enter a term under **Search Packages** and select **Search** to populate the **Select Package** list, or enter the package name directly. Packages can be pulled from your own trusted repository rather than the public one.

| Field                       | Description                                                                                                                                                                            |
| --------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Search Packages             | A term to search the Chocolatey repository with.                                                                                                                                       |
| Select Package              | The matching package to use, which populates the fields below.                                                                                                                         |
| Chocolatey Package Name     | The package to install, for example `googlechrome`.                                                                                                                                    |
| Application Name            | The name the application will appear under in Intune.                                                                                                                                  |
| Description                 | Optional text shown in Intune and the Company Portal.                                                                                                                                  |
| Custom Repository URL       | An alternative Chocolatey feed to install from, for use with a private or internal repository.                                                                                         |
| Custom Chocolatey Arguments | Additional arguments passed to the install command, entered with their full syntax and flags. Variables are supported, for example `--install-arguments '/S /KEY=%customlicensekey%'`. |
| Install as system           | Installs under the SYSTEM account rather than as the signed-in user. Enabled by default.                                                                                               |
| Disable Restart             | Suppresses any device restart after installation. Enabled by default.                                                                                                                  |
| Mark for Uninstallation     | Deploys the application with an uninstall intent, so it is removed from targeted devices instead of installed.                                                                         |

{% hint style="info" %}
Chocolatey deployments use a [prepared IntuneWin file](https://github.com/CyberDrain/CIPP/blob/dev/backend/AddChocoApp/IntunePackage.intunewin?raw=true) containing `install.ps1` and `uninstall.ps1`, which install Chocolatey and then run the install or uninstall command. Intune receives Chocolatey's own exit code, so a failed install or a required restart is reported as such. An application keeps the package it was deployed with, so delete it and deploy it again to get a newer one. You are strongly encouraged to download and inspect this package before using it, and you can substitute your own in a fork if you would rather not rely on it.
{% endhint %}

**Microsoft Office**

Deploys Microsoft 365 Apps using Intune's built-in Office suite deployment.

| Field                           | Description                                                                                                                                                                                                                 |
| ------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Excluded Apps                   | The applications to leave out of the installation. Access, Excel, OneNote, Outlook, PowerPoint, Publisher, Teams, Word, Skype For Business and Bing can each be excluded.                                                   |
| Update Channel                  | The servicing channel the installation is tied to: Current Channel, Current (Preview), Monthly Enterprise, Semi-Annual Enterprise or Semi-Annual Enterprise (Preview).                                                      |
| Languages                       | The language packs to install alongside the applications. At least one is required. Only the languages Microsoft 365 Apps can be deployed in are offered, for example English (`en-US`) but not English (United Kingdom). |
| Use Shared Computer Activation  | Licences the installation per session rather than per device, for multi-user machines such as session hosts.                                                                                                                |
| 64 Bit (Recommended)            | Installs the 64-bit build. Enabled by default.                                                                                                                                                                              |
| Remove other versions           | Uninstalls existing Office installations as part of the deployment. Enabled by default.                                                                                                                                     |
| Accept License                  | Accepts the licence terms on the user's behalf so the installation runs without prompting. Enabled by default.                                                                                                              |
| Use Custom XML Configuration    | Replaces the options above with a configuration XML of your own.                                                                                                                                                            |
| Custom Office Configuration XML | The configuration to apply when the switch above is enabled. Every other Office option on this form is ignored when custom XML is supplied. Use the [Office Customization Tool](https://config.office.com/) to generate it. |

**Microsoft Edge**

Deploys Microsoft Edge using Intune's built-in Edge deployment. Nothing is packaged or uploaded; Intune installs it from Microsoft's own source. Edge is a singleton per tenant, so a tenant that already has it is skipped rather than given a second copy.

| Field            | Description                                                                                                         |
| ---------------- | ------------------------------------------------------------------------------------------------------------------- |
| Edge Channel     | The servicing channel the installation follows: Stable, Beta or Dev. Stable is used when this is left empty.        |
| Display Language | The language the browser interface is shown in. Optional, and left to the device's own language when it is not set. |

**Custom Application**

Packages a pair of PowerShell scripts as a Win32 application, for anything that is not covered by the other types.

| Field                                               | Description                                                                                                                                                                                                                                 |
| --------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Application Name                                    | The name the application will appear under in Intune.                                                                                                                                                                                       |
| Publisher                                           | The publisher shown in Intune and the Company Portal. Defaults to CIPP when left blank.                                                                                                                                                     |
| Description                                         | Optional text shown in Intune and the Company Portal.                                                                                                                                                                                       |
| Install Script (PowerShell)                         | The script contents that install the application, uploaded to Intune as `install.ps1`.                                                                                                                                                      |
| Uninstall Script (PowerShell, Optional)             | The script contents that remove the application, uploaded as `uninstall.ps1`. Leaving this blank means the application has no uninstall action.                                                                                             |
| Use Detection Script instead of file/path detection | Swaps the two path detection fields for a detection script.                                                                                                                                                                                 |
| Detection Path                                      | The file or folder that indicates the application is installed, for example `C:\Program Files\MyApp`. When left blank, CIPP creates a detection rule looking for a marker file under `%ProgramData%\CIPPApps\` named after the application. |
| Detection File/Folder Name                          | A specific file to look for inside the detection path, for example `app.exe`. When left blank, the last segment of the detection path is treated as the item to detect.                                                                     |
| Detection Script                                    | The script that verifies the application is installed, used when script detection is enabled. Exiting with code 0 and writing to STDOUT counts as detected.                                                                                 |
| Install as System                                   | Runs the scripts under the SYSTEM account rather than as the signed-in user. Enabled by default.                                                                                                                                            |
| Disable Restart                                     | Suppresses any device restart after installation. Enabled by default.                                                                                                                                                                       |
| Run as 32-bit on 64-bit system                      | Forces the scripts to run in 32-bit PowerShell. Leave off unless the application requires it.                                                                                                                                               |
| Enforce signature check                             | Requires the scripts to be digitally signed before Intune will run them.                                                                                                                                                                    |
| Mark for Uninstallation                             | Deploys the application with an uninstall intent, so it is removed from targeted devices instead of installed.                                                                                                                              |

**Win32 App and macOS Package (from an application template)**

Installers and packages are uploaded in [application-templates.md](application-templates.md "mention"), so these types deploy an application saved in a template rather than asking for a file. **Application from a template** lists every Win32 App or macOS Package in your templates, named with the template it belongs to. Leaving the assignment below unset keeps the one saved in the template; choosing one replaces it for this deployment only.

**Assignment Options**

Every application type offers the same assignment choices at the bottom of the form.

| Option                          | Description                                                                                                                                                                                                                         |
| ------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Do Not Assign                   | Creates the application in Intune without targeting anyone.                                                                                                                                                                         |
| Assign to All Users             | Targets all licensed users in each selected tenant.                                                                                                                                                                                 |
| Assign to All Devices           | Targets all devices in each selected tenant.                                                                                                                                                                                        |
| Assign to All Users and Devices | Targets both of the above.                                                                                                                                                                                                          |
| Assign to Custom Group          | Targets groups. With a single tenant selected this is a picker of that tenant's groups. With several tenants or All Tenants it is a text field taking group display names separated by commas, where `*` may be used as a wildcard. |
| Exclude group(s)                | Shown for every option except Do Not Assign. The same picker or name field as above, for the groups to exclude.                                                                                                                     |
| Also make available to all users in Company Portal, so they can reinstall it themselves | Shown for MSP Vendor App, Store App, Chocolatey App, and Custom Application when assigning to All Devices or a custom group, unless the application is marked for uninstallation. Also makes the application Available to All Users, so users can reinstall it from Company Portal. |

{% hint style="info" %}
With several tenants selected, group names are matched by display name in each tenant, so a wildcard such as `SEC-Workstations*` lets one deployment target similarly named groups in each customer without listing them individually. A picker is only offered for a single tenant because a group belongs to one tenant; picking also avoids a mistyped or renamed exclude group silently matching nothing. Changing the tenant selection clears any picked groups.
{% endhint %}

</details>

<details>

<summary>Sync VPP</summary>

Triggers a sync of all Apple Volume Purchase Program (VPP) tokens for the selected tenant, so that recently purchased licences and applications are pulled into Intune.

</details>

## Table Details

The properties returned are for the Graph resource type `mobileApp`. For more information on the properties please see the [Graph documentation](https://learn.microsoft.com/en-us/graph/api/resources/intune-apps-mobileapp?view=graph-rest-beta#properties).

CIPP adds the following columns by resolving each application's assignments against the groups in the tenant:

| Column         | Description                                                                                                                                                                                                       |
| -------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| App Assignment | The targets the application is assigned to, each followed by its assignment intent in brackets. Group assignments show the group's display name, and broad assignments show as All Devices or All Licensed Users. |
| App Exclude    | The groups that are excluded from the application's assignments, each followed by the assignment intent in brackets.                                                                                              |

## Table Actions

<table><thead><tr><th>Action</th><th>Description</th><th data-type="checkbox">Bulk Action Available</th></tr></thead><tbody><tr><td>View Application</td><td>Opens the <a data-mention href="app.md">app.md</a> page for the application, where you can see and remove its individual assignments.</td><td>false</td></tr><tr><td>Assign to All Users</td><td>Assigns the application to all licensed users in the tenant using the chosen assignment intent, with optional exclusion groups and an optional assignment filter.</td><td>true</td></tr><tr><td>Assign to All Devices</td><td>Assigns the application to all devices in the tenant using the chosen assignment intent, with optional exclusion groups and an optional assignment filter.</td><td>true</td></tr><tr><td>Assign Globally (All Users / All Devices)</td><td>Assigns the application to both all licensed users and all devices in the tenant using the chosen assignment intent, with optional exclusion groups and an optional assignment filter.</td><td>true</td></tr><tr><td>Assign to Custom Group</td><td>Assigns the application to specific groups, or excludes specific groups from it, using the chosen assignment intent and an optional assignment filter. Selecting Exclude together with Replace and no groups clears all existing exclusions while leaving the included assignments in place.</td><td>true</td></tr><tr><td>Save as Template</td><td>Saves the selected application(s) as a named application template that can be redeployed to other tenants from Application Templates. Greyed out for anything other than a Microsoft Office or Microsoft Edge deployment, because every other template type is rebuilt from a package or a script at deployment and a Win32 application's uploaded installer content stays inside Intune. Rebuild one of those as a Custom Application whose install script fetches the installer.</td><td>true</td></tr><tr><td>Remove All Assignments</td><td>Removes every assignment from the application, including exclusions, so it is no longer offered or pushed. Devices that already have the application generally keep it installed; assign it with the Uninstall intent to remove it from them. Android Enterprise dedicated, fully managed and corporate-owned work profile devices are the exception: they uninstall an app whose Required assignment is removed. Refused for an application that a policy set assigns; remove it from the policy set first. To remove a single assignment, use the <a data-mention href="app.md">app.md</a> page.</td><td>true</td></tr><tr><td>Delete Application</td><td>Removes the application from Intune for the tenant. This also removes its assignments, and the application will be uninstalled or stop being offered depending on how it was assigned. Turn on <strong>Remove supersedence and dependency links before deleting</strong> when Intune blocks deletion because the application is linked to another app.</td><td>true</td></tr><tr><td>More Info</td><td>Opens the Extended Info flyout with the full details for the selected row.</td><td>false</td></tr></tbody></table>

{% hint style="info" %}
Every assignment action offers an assignment mode. **Append** keeps the existing assignments and adds or overwrites only the targets you selected. **Replace** overwrites existing assignments, and for Assign to Custom Group it replaces only the direction you chose (include or exclude) and leaves the other direction intact. Include + Replace also removes any All Users or All Devices targets, so the picked groups become the only include targets; Exclude + Replace keeps them.
{% endhint %}

{% hint style="warning" %}
Choosing the Uninstall intent creates an uninstall assignment, which will remove the application from the targeted devices rather than simply unassigning it.
{% endhint %}

## Deployment Status

The **More Info** flyout begins with a **Deployment Status** section, showing how the application has deployed in the same way as the Device status and User status pages in the Microsoft Intune admin center. The section has a **Devices** tab and a **Users** tab, each labelled with its number of rows, and above the table a chip for each status counts how many rows are in it.

**Devices**

| Column              | Description                                                                                               |
| ------------------- | --------------------------------------------------------------------------------------------------------- |
| Device Name         | The name of the device.                                                                                   |
| User Principal Name | The user associated with the device's status.                                                             |
| Status              | The installation state of the application on the device, for example installed, failed or not installed.  |
| Status Detail       | Intune's explanation of the installation state, followed by the error code where the installation failed. |
| Platform            | The device's platform.                                                                                    |
| Last Reported       | When the device last reported its status.                                                                 |

**Users**

| Column              | Description                                                                                                                                             |
| ------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------- |
| User Principal Name | The user's sign-in name.                                                                                                                                |
| User Name           | The user's display name.                                                                                                                                |
| Status              | The user's overall result: Failed if any of their devices failed, otherwise Install pending, Not installed, Installed or Not applicable, in that order. |
| Status Detail       | How many of the user's devices are installed, failed, pending, not installed and not applicable.                                                        |
| Device Count        | The number of the user's devices the application applies to.                                                                                            |
| Last Reported       | When the user's status was last reported. Empty where Intune does not report it.                                                                        |

{% include "../../../../.gitbook/includes/feature-request.md" %}
