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

## Actions

| Action                    | View      | Description                                                              |
| ------------------------- | --------- | ------------------------------------------------------------------------ |
| View App Install Failures | By app    | Opens the application's **Install Failures** tab.                        |
| View Device               | By device | Opens the device in CIPP.                                                |
| View in Intune            | By device | Opens the device in the Microsoft Intune admin center.                   |
| Sync Device               | By device | Asks the device to check in with Intune, which retries the installation. |
| Reboot Device             | By device | Restarts the device.                                                     |

{% include "../../../../.gitbook/includes/feature-request.md" %}
