# View Application

Opens from **View Application** on the [Applications](list.md) list and shows one Intune application, how it is assigned, and how it has deployed.

The header shows the application type, its ID, when it was last changed, and a link to the application in the Microsoft Intune admin center. Select the application's name in the header to switch to another application in the same tenant. The **Actions** menu has the same actions as the Applications list: assign the application, save it as a template, remove all of its assignments, or delete it.

The page has two tabs: **Overview**, which holds the Application, Assignments, and Deployment Status cards, and **Install Failures**.

## Application

The application's publisher, version, publishing state, whether it is featured in the Company Portal and when it was created. For a Win32 application this also shows the install and uninstall commands, whether it installs as the user or the system, its restart behaviour and its first detection rule.

## Assignments

One row per assignment: who it targets (all users, all devices or a group), whether it includes or excludes that target, the assignment intent and any device filter. The Filter column only appears when an assignment uses one.

| Action            | Description                                                                                                                                                                       |
| ----------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Remove assignment | Removes that one assignment and keeps the application's other assignments as they are. Greyed out on an assignment that comes from a policy set; change it on the policy set instead. |

## Deployment Status

The same Devices and Users install status as the **More Info** flyout on the Applications list.

## Install Failures

Shows where this application failed to install, read from Intune when you open the tab. It opens grouped by error code, with what each code means and how many devices it affects; select a row for what to try and the devices behind it. Switch to **By device** to list each failed device with its error, where the row actions open, sync, or restart the device. The Intune policy and app alert links to this tab for each failing application. [App Install Failures](install-failures.md) shows the same for every application in the tenant.

{% include "../../../../.gitbook/includes/feature-request.md" %}
