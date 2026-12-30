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

## Organisation Bookmarks

The **Organisation Bookmarks** card adds groups of pages to everyone's Bookmarks, each as a collapsible entry above the user's own **My Bookmarks**. Users cannot remove or reorder them. When no group applies to a user, My Bookmarks starts expanded.

Select **Add Group** to add a group, up to 10; the button is greyed out once there are 10. Each group has arrows to move it up or down, which sets the order the groups are shown in, and a bin to remove it.

| Field          | Description                                                                                         |
| -------------- | --------------------------------------------------------------------------------------------------- |
| Group name     | The heading the group is shown under. Required.                                                     |
| Shown to roles | The CIPP roles that see the group. Leave it empty to show the group to everyone.                    |
| Pages          | The pages in the group, listed in the order they are picked. Remove and re-add a page to move it.   |

Select **Save Bookmarks** to apply the groups. They are saved separately from the other settings on this page. Up to 25 pages are kept in each group. A group with no pages is not shown to anyone.

A page that is in a group a user can see is shown once, in that group, even if the user had bookmarked it themselves. A user who cannot open a page in a group still sees its link.

{% hint style="info" %}
If offboarding defaults were already saved for all users before this page existed, they start out enforced, which matches how they behaved before.
{% endhint %}

{% include "../../../../.gitbook/includes/feature-request.md" %}
