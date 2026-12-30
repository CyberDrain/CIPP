# Policy Failures

Lists the Intune configuration policies on the selected tenant that have at least one device in an error or conflict state, matching the assignment failures view in the Microsoft Intune admin center. Settings catalog policies, device configuration profiles, administrative templates and endpoint security policies are all covered. Use it to find which policies are failing and on which devices, then drill into a policy to see the settings at fault and the other policies a conflicting setting clashes with.

## Table Details

| Column           | Description                                                                    |
| ---------------- | ------------------------------------------------------------------------------ |
| Display Name     | The name of the policy.                                                        |
| Policy Type Name | The kind of policy, as Intune names it, for example a settings catalog policy. |
| Platform         | The platform the policy applies to.                                            |
| Error Devices    | The number of devices on which the policy is in an error state.                |
| Conflict Devices | The number of devices on which the policy conflicts with another policy.       |

Policies with no devices in error or conflict are left out, so an empty table means nothing is failing.

## Policy Details

Selecting a row opens a flyout with the policy's details and two tables for that policy. If part of the detail cannot be loaded, a warning above the tables says which part, and the rest still loads.

The tables appear first. The conflicting policies are looked up afterwards and filled in when they are ready, which usually takes under a minute. If that lookup fails, no conflicting policies are shown at all, since a partial list could leave out the policy causing the conflict; refresh the table to try again.

**Failing Settings**

One row per setting in the policy that is in error or conflict on at least one device.

| Column               | Description                                                                                                                                                                                                                                                                                               |
| -------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Setting Name         | The setting that is failing.                                                                                                                                                                                                                                                                              |
| Error Devices        | The number of devices on which the setting is in an error state.                                                                                                                                                                                                                                          |
| Conflict Devices     | The number of devices on which the setting conflicts with another policy.                                                                                                                                                                                                                                 |
| Conflicting Policies | The other policies that set the same setting and are in conflict on the same devices, each with how many of this policy's conflicting devices it is also in conflict on. That count is for the whole policy, not for the one setting; select a device to see what conflicts on it. Filled in for device configuration profiles and settings catalog policies only. For a settings catalog policy, only other settings catalog policies are named, so a clash with a device configuration profile shows None found. |

When some conflicting devices cannot be matched to another policy, a notice above the tables says how many. CIPP then checks those devices for policies that have since been deleted, which can still cause a conflict, and lists any it finds. This check can take a few minutes on a policy with many unmatched devices.

**Devices**

One row for each device on which the policy is in error or conflict.

| Column                        | Description                                                  |
| ----------------------------- | ------------------------------------------------------------ |
| Device Name                   | The name of the device.                                      |
| UPN                           | The user the policy was evaluated for on the device.         |
| Report Status                 | Whether the policy is in error or in conflict on the device. |
| Last Reported                 | When the device last reported its state for the policy.      |

### Checking one device

Selecting a device row opens a second flyout with the exact answer for that device and policy. It works for every policy type and takes a few seconds.

**Failing settings on this device** lists the settings of the policy that are in error or conflict on the device, with the status and error code Intune reports. For a settings catalog policy, Conflicting Policies names the other settings catalog policies on the device that set the same setting. A status of Conflict in the other policy only means this policy does not report the setting as failing on the device, while the other policy reports a conflict on it. Intune does not report settings for every type of policy, so this table can be empty.

**Other policies in conflict on this device** lists every other policy in conflict on the device, whatever its type, so it also shows a clash between a settings catalog policy and a device configuration profile. It is left out for a device in error.

| Column                   | Description                                                                                                                                                                                  |
| ------------------------ | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Policy Name              | The name of the other policy.                                                                                                                                                                |
| Sets Setting In Conflict | Whether the policy sets one of the settings in conflict. Shown for settings catalog policies; Unknown for other policy types and for deleted policies, which can no longer be read.          |
| Policy State             | Deleted when the device still reports a settings catalog policy that no longer exists. Such a policy can still cause the conflict until the device checks in again.                          |
| Policy Type              | The kind of policy, as Intune names it.                                                                                                                                                      |

If one of the two tables cannot be loaded, a warning says which, and the other still shows.

Each device row offers **View Device**, which opens the device's [View Device](devices/device/README.md) page in CIPP, and **View in Intune**, which opens the device in the Microsoft Intune admin center in a new tab.

## Table Actions

<table><thead><tr><th>Action</th><th>Description</th><th data-type="checkbox">Bulk Action Available</th></tr></thead><tbody><tr><td>Open Intune</td><td>Opens the selected tenant in the Microsoft Intune admin center in a new tab.</td><td>false</td></tr><tr><td>More Info</td><td>Opens the Extended Info flyout with the full details for the selected row.</td><td>false</td></tr></tbody></table>

{% include "../../../../.gitbook/includes/feature-request.md" %}
