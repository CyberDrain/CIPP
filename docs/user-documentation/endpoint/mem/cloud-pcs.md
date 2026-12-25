---
description: Manage Windows 365 Cloud PCs across your Microsoft 365 tenants.
hidden: true
noIndex: true
---

# Windows 365

The Windows 365 page lists the Windows 365 Cloud PCs in the selected tenant, with each one's user, status, licence, provisioning policy, image and disk encryption. From here you can restart a Cloud PC, check whether its user can connect, rename it, create a restore point or restore it to one, reprovision it, and end its grace period.

CIPP needs the **CloudPC.ReadWrite.All** permission for this page. Run a permissions check on the CIPP settings page, then refresh the tenant's permissions (CPV) so existing tenants get it. A tenant without Windows 365 shows no Cloud PCs.

To keep Windows 365 user settings and provisioning policies the same in every tenant, use the **Windows 365 user setting** and **Windows 365 provisioning policy** baselines.

## Table Details

The table shows each Cloud PC's connection health from Windows 365's last check, and the last action run on it and whether it is still running. Windows 365 runs one action at a time on a Cloud PC, so another action is refused until the running one has finished.

The properties returned are for the Graph resource type `cloudPC`. For more information on the properties please see the [Graph documentation](https://learn.microsoft.com/graph/api/resources/cloudpc?view=graph-rest-beta#properties).

| Filter          | Shows                                                                                   |
| --------------- | --------------------------------------------------------------------------------------- |
| Provisioned     | Cloud PCs that are ready to use.                                                        |
| In grace period | Cloud PCs whose licence or provisioning policy was removed. They are deprovisioned when the grace period ends. |
| Failed          | Cloud PCs that failed to provision.                                                     |

## Table Actions

| Action               | Description                                                                                                                                                                           | Bulk Action Available |
| -------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | --------------------- |
| View Device          | Opens the Cloud PC's Intune device page in CIPP. Not offered for Windows 365 Business Cloud PCs, which are not managed by Intune.                                                       | No                    |
| Restart              | Restarts the Cloud PC. Anyone signed in is disconnected while it restarts.                                                                                                                     | Yes                   |
| Check Connection     | Runs Windows 365's connection check, which tests whether its user can connect and can briefly disconnect anyone signed in. The result shows in the Connection column within a few minutes.                                                 | Yes                   |
| Rename               | Changes the name shown in Windows 365, up to 64 characters.                                                                                                                            | No                    |
| Create Restore Point | Takes a restore point of the Cloud PC now, in addition to the automatic ones.                                                                                                          | Yes                   |
| Restore              | Restores the Cloud PC to a restore point you pick from its list, newest first. Anything saved after that point is lost.                                                                              | No                    |
| Reprovision          | Replaces the Cloud PC with a new one from its provisioning policy. Everything on it is deleted, including the user's files and apps.                                                  | Yes                   |
| End Grace Period     | Deprovisions a Cloud PC in its grace period straight away instead of waiting for the grace period to end. Everything on it is deleted. Only offered for Cloud PCs in their grace period. | Yes                   |
