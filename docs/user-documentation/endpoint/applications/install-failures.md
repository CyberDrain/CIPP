# App Install Failures

Shows the Intune applications that failed to install in the selected tenant, with the error Intune reported. Use it to see which applications are failing, which error is behind most of the failures, and which devices are affected. Works with **All Tenants**.

The list comes from the app install status report that CIPP syncs every night, so a fix shows up after the next sync. With a single tenant selected, use **Sync** to request a new report sooner. For each application the report keeps up to 50 failed devices, and the page says so when an application has more; the **Install Failures** tab on the [application](app.md) reads Intune directly and always shows all of them.

## Views

Switch between three views with the buttons above the table.

| View          | Description                                                                                                  |
| ------------- | ------------------------------------------------------------------------------------------------------------ |
| By app        | One row per failing application, with the number and share of failed devices and its most common error code. |
| By error code | One row per error code, with what it means and how many devices and applications it affects.                  |
| By device     | One row per device, with the number of applications failing on it.                                            |

## Summary

| Card                   | Description                                                                                         |
| ---------------------- | --------------------------------------------------------------------------------------------------- |
| Failing apps           | Number of applications with at least one failed install.                                            |
| Affected devices       | Number of devices with at least one failed install.                                                 |
| Most common error      | The error code seen on the most installs. Hover over it to see what the code means.                 |
| App with most failures | The application that failed on the most devices. Select it to open its **Install Failures** tab.    |

## More Info

Select a row to see more. In **By error code** it explains what the code means and what to try, with a link to Microsoft's app installation error reference, and lists the affected devices. In **By device** it lists the applications failing on that device with the advice for each. CIPP explains the most common codes; for any other code it shows the message Intune gave.

## Table Actions

The actions available depend on the view. **By app** offers **View App Install Failures**, **By device** offers the device actions, and **By error code** has none.

<table><thead><tr><th>Action</th><th>Description</th><th data-type="checkbox">Bulk Action Available</th></tr></thead><tbody><tr><td>View App Install Failures</td><td>Opens the application's <strong>Install Failures</strong> tab.</td><td>false</td></tr><tr><td>View Device</td><td>Opens the device in CIPP.</td><td>false</td></tr><tr><td>View in Intune</td><td>Opens the device in the Microsoft Intune admin center.</td><td>false</td></tr><tr><td>Sync Device</td><td>Asks the device to check in with Intune, which retries the installation. From a single row it opens a panel showing the sync status.</td><td>true</td></tr><tr><td>Reboot Device</td><td>Restarts the device.</td><td>true</td></tr><tr><td>More Info</td><td>Opens the Extended Info flyout with the full details for the selected row.</td><td>false</td></tr></tbody></table>

{% include "../../../../.gitbook/includes/feature-request.md" %}
