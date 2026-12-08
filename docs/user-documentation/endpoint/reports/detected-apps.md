# Discovered Apps

Lists the applications Intune has detected across the enrolled devices in the selected tenant, with how many devices each one is installed on. This is a software inventory rather than a list of what CIPP or Intune has deployed, so applications installed outside Intune appear here too. Filter buttons narrow the list to Windows, macOS, iOS or Android applications.

## Filters

| Filter       | Shows                                     |
| ------------ | ----------------------------------------- |
| Windows Apps | Applications detected on Windows devices. |
| macOS Apps   | Applications detected on macOS devices.   |
| iOS Apps     | Applications detected on iOS devices.     |
| Android Apps | Applications detected on Android devices. |

## Table Details

The properties returned are for the Graph resource type `detectedApp`. For more information on the properties please see the [Graph documentation](https://learn.microsoft.com/en-us/graph/api/resources/intune-devices-detectedapp?view=graph-rest-beta#properties).

{% hint style="info" %}
Device Count is how many enrolled devices report the application installed. The same application appears once per version, so a product mid-upgrade shows as several rows with the count split between them.
{% endhint %}

{% hint style="warning" %}
Unmanaged applications are only collected from devices marked as corporate owned. On personal devices Intune never inventories applications it does not manage, so the picture here is incomplete for a tenant with personally owned devices enrolled.
{% endhint %}

{% hint style="info" %}
Intune refreshes this inventory roughly every seven days per device, counted from that device's enrolment date rather than on a tenant-wide schedule, so a newly installed application can take a while to appear. Applications collected by the Intune Management Extension for Win32 apps refresh every 24 hours instead.
{% endhint %}

When the data source is cached, the table reads the app inventory CIPP has collected instead of querying Intune live, and **Size In Byte** is not shown because the cached inventory does not include it. **Sync Discovered Apps** refreshes that inventory. Intune has to build an app inventory export before CIPP can read it: the first sync asks Intune to build one, and syncing again a few minutes later reads it.

## Devices With the App

Selecting a row opens a flyout listing the devices that report that version of the application, with each device's name, primary user, operating system and version, compliance state, and last sync time.

<table><thead><tr><th>Action</th><th>Description</th><th data-type="checkbox">Bulk Action Available</th></tr></thead><tbody><tr><td>View Device</td><td>Opens the device's <a href="../mem/devices/device/README.md">View Device</a> page in CIPP.</td><td>false</td></tr><tr><td>View in Intune</td><td>Opens the device in the Microsoft Intune admin center.</td><td>false</td></tr><tr><td>Sync Device</td><td>Asks the device to check in with Intune straight away, after confirmation.</td><td>true</td></tr><tr><td>Add to Group</td><td>Adds the device to the Entra ID groups you select.</td><td>true</td></tr><tr><td>Run Remediation Script</td><td>Runs the Intune remediation script you select on the device.</td><td>true</td></tr></tbody></table>

To see which applications a particular device reports, use the Detected Applications section on [device.md](../mem/devices/device/README.md "mention").

{% include "../../../../.gitbook/includes/feature-request.md" %}
