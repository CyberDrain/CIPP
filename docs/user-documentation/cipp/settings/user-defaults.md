---
description: Set the default preferences for everyone who uses CIPP and choose which ones users cannot change.
---

# User Preference Defaults

This page sets the starting values of the [User Preferences](../../shared-features/menu-bar/user-settings.md) for everyone who uses the instance. It is reached from the **User Preference Defaults** card on the General settings tab and needs permission to change application settings.

Each setting is described on the User Preferences page. **Table view on small screens** and **Preselect my account on Microsoft portal links (login_hint)** are personal choices and are not offered here.

## Defaults and Enforced Settings

A default applies to a user until they change that setting in their own preferences. Changing a default later reaches everyone who has not chosen their own value.

The **Settings users cannot change** card enforces a setting instead. An enforced setting always uses the value saved here, and users see it greyed out in their preferences.

| Setting                                   | What enforcing it does                                                                 |
| ----------------------------------------- | -------------------------------------------------------------------------------------- |
| Offboarding defaults                      | Every technician starts an offboarding with the same options selected. A tenant's own offboarding defaults still replace them for that tenant. |
| Added attributes when creating a new user | Every technician gets the same extra fields on the new user form.                      |
| Default usage location                    | Every technician gets the same usage location pre-selected for a new user.             |
| Portal links                              | Every technician sees the same Microsoft portal shortcuts.                             |

The other settings on this page, such as page size, bookmarks and compact navigation, are defaults only and cannot be enforced.

Select **Save Changes** to apply the defaults and the enforced settings.

{% hint style="info" %}
If offboarding defaults were already saved for all users before this page existed, they start out enforced, which matches how they behaved before.
{% endhint %}

{% include "../../../../.gitbook/includes/feature-request.md" %}
