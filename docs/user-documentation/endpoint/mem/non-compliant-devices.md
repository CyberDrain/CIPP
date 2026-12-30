# Non-Compliant Devices

Shows which compliance settings are making devices non-compliant, the same data as the noncompliant devices and settings report in the Microsoft Intune admin center. Failing settings are grouped per policy and ranked by how many devices they affect, so the settings worth fixing first are at the top, and each one opens to the devices failing it.

{% hint style="info" %}
This page always reads cached data. **Sync** asks Intune to prepare the report, which takes a few minutes, and refreshes the devices' compliance states; the table reloads by itself when the sync is done, and the table's refresh button reloads it at any time. If Intune has not finished within eight minutes the sync is reported as failed, and a later sync reads the report. If nothing has been collected yet, or every device is compliant, the page says that no failing compliance settings are cached for the tenant.
{% endhint %}

## Views

The toggle in the table's header chooses how the table lists the failures. The charts stay the same in every view, and the page address keeps the chosen view, so a link or a refresh opens the same one.

| View       | Description                                                                                             |
| ---------- | ------------------------------------------------------------------------------------------------------- |
| By setting | One row per failing setting in each policy, opening to the devices failing it. This is the default.     |
| By device  | One row per non-compliant device, opening to the settings it fails.                                     |
| All rows   | One row per device per failing setting, so a device failing several settings appears once for each one. |

## Top Failing Settings

A bar chart of the ten failing settings that affect the most devices, with one bar per setting and its device count. Where the same setting fails under more than one policy, the bar label names the policy as well. The total shows the number of distinct non-compliant devices, so a device failing several settings is counted once.

Selecting a bar filters the table to that setting, in whichever view is selected. A **Filtered** chip appears above the charts while a filter is applied, and removing the chip clears it.

## Non-Compliant Devices by OS

A donut chart of the non-compliant devices broken down by operating system. Selecting a segment filters the table to devices running that operating system, the same way as the bar chart.

## Failing Compliance Settings

The **By setting** view, with one row per failing setting in each policy.

| Column          | Description                                                                                                                    |
| --------------- | ------------------------------------------------------------------------------------------------------------------------------ |
| Setting Name    | The compliance setting the devices are failing.                                                                                |
| Policy Name     | The compliance policy the setting belongs to.                                                                                  |
| Built In Policy | Whether the setting belongs to Intune's built-in Default Device Compliance Policy rather than a compliance policy of your own. |
| Devices         | The number of devices failing the setting.                                                                                     |
| Error Count     | How many of the failing devices report the setting with an error status.                                                       |

{% hint style="info" %}
Settings under the built-in Default Device Compliance Policy fail for reasons such as a device having no compliance policy assigned, rather than a setting you configured. Fixing them means assigning a compliance policy or dealing with the device itself.
{% endhint %}

## Failing Devices

Selecting a row in **Failing Compliance Settings** opens a flyout listing the devices failing that setting.

| Column              | Description                                                                                                                         |
| ------------------- | ----------------------------------------------------------------------------------------------------------------------------------- |
| Device Name         | The name of the device.                                                                                                             |
| Setting Status      | The state Intune reports for the setting on the device.                                                                             |
| Error Code          | The Intune error code for the failure, shown in hexadecimal with the original number in brackets, ready to search for.              |
| User Principal Name | The user the setting was evaluated for.                                                                                             |
| Compliance State    | The device's current overall compliance state, which tells a device still in its grace period apart from one that is non-compliant. |
| Os                  | The device's operating system.                                                                                                      |
| Os Version          | The device's operating system version.                                                                                              |

Each device row offers the following actions.

<table><thead><tr><th>Action</th><th>Description</th><th data-type="checkbox">Bulk Action Available</th></tr></thead><tbody><tr><td>View Device</td><td>Opens the device's <a data-mention href="devices/device/README.md">View Device</a> page in CIPP.</td><td>false</td></tr><tr><td>Sync Device</td><td>Opens the sync status drawer for the device, where <strong>Sync now</strong> asks the device to check in with Intune and the drawer follows the sync's progress. See <a data-mention href="devices/README.md">Devices</a> for the drawer. With several devices selected, it asks each of them to check in without opening the drawer.</td><td>true</td></tr></tbody></table>

## Non-Compliant Devices

The **By device** view, with one row per device, the devices failing the most settings first. Each row offers the **View Device** and **Sync Device** actions described above.

| Column              | Description                                                                                                                         |
| ------------------- | ----------------------------------------------------------------------------------------------------------------------------------- |
| Device Name         | The name of the device.                                                                                                             |
| User Principal Name | The user the settings were evaluated for.                                                                                           |
| Os                  | The device's operating system.                                                                                                      |
| Os Version          | The device's operating system version.                                                                                              |
| Compliance State    | The device's current overall compliance state, which tells a device still in its grace period apart from one that is non-compliant. |
| Setting Count       | The number of compliance settings the device is failing.                                                                            |
| Policy Count        | The number of compliance policies those settings belong to.                                                                         |
| Settings            | The failing settings themselves, which open as a list without leaving the table.                                                    |

Selecting a row opens a flyout listing the settings failing on that device.

| Column          | Description                                                                                                                    |
| --------------- | ------------------------------------------------------------------------------------------------------------------------------ |
| Policy Name     | The compliance policy the setting belongs to.                                                                                  |
| Setting Name    | The compliance setting the device is failing.                                                                                  |
| Setting Status  | The state Intune reports for the setting on the device.                                                                        |
| Error Code      | The Intune error code for the failure, shown in hexadecimal with the original number in brackets, ready to search for.         |
| Built In Policy | Whether the setting belongs to Intune's built-in Default Device Compliance Policy rather than a compliance policy of your own. |

## Failing Settings per Device

The **All rows** view, with one row per device per failing setting. It shows the device columns and the setting columns from the tables above side by side, which suits sorting, filtering and exporting, and each row offers the **View Device** and **Sync Device** actions. A device repeats in this view, so the actions are not offered for a selection of rows.

{% include "../../../../.gitbook/includes/feature-request.md" %}
