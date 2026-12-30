# Intune Assignments

The Intune Assignments tab of the [View Individual User](README.md) page lists every Intune policy, app, script and enrollment profile assigned to the user, either directly through a group they belong to or to All users, and says whether each one applies or is excluded. Use it to answer "what is this user getting from Intune, and why?" without opening each policy's assignments in turn.

The page header and the user switcher are the same as on the user's other tabs.

## How Status Is Worked Out

Policies, apps and profiles come from the Intune data CIPP collects each day, and the note above the table says when it was last collected. Group memberships are checked live, so nested and dynamic groups count as soon as Entra ID reflects them. Assignment filters are listed but not evaluated, because whether a filter matches depends on properties of the device at check-in.

| Status                                  | Meaning                                                                                                                                         |
| --------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------- |
| Applies                                 | At least one assignment targets it with no assignment filter, and nothing excludes it.                                                          |
| Applies if the filter matches           | Every assignment that targets it carries an assignment filter. It applies only where the filter matches.                                        |
| Excluded                                | Every assignment that would target it is cancelled by an exclusion of the same kind.                                                            |

If CIPP has not yet collected any Intune data for the tenant, the table stays empty and a warning above it says so.

## Table Details

| Column       | Description                                                                                                                                       |
| ------------ | ------------------------------------------------------------------------------------------------------------------------------------------------- |
| Category     | The kind of Intune object, for example Intune Configuration Profile, Intune Compliance Policy, Intune Application or Autopilot Deployment Profile. |
| Display Name | The name of the policy, app or profile.                                                                                                           |
| Status       | Whether it applies, as described above.                                                                                                           |
| Intent       | For apps, how the app is assigned: Required, Available, Uninstall or Available without enrollment. Blank for everything else.                    |
| Assigned Via | The user's groups, or All users, through which it is assigned. Assignments to All devices or device groups are not listed for a user.        |
| Excluded Via | The user's groups that exclude it.                                                                                                                |
| Filter       | The assignment filters on the matching assignments, with whether each one includes or excludes.                                                    |
| Type         | The Intune object type or platform, for example `windows10GeneralConfiguration` or `windows10`.                                                    |

An app assigned with more than one intent, for example Required to one group and Uninstall to another, gets a row for each intent.

## Table Actions

<table><thead><tr><th>Action</th><th>Description</th><th data-type="checkbox">Bulk Action Available</th></tr></thead><tbody><tr><td>View policy</td><td>Opens the policy on the CIPP page it is managed from, such as <strong>Configuration Policies</strong>, <strong>Compliance Policies</strong>, <strong>App Policies</strong>, <strong>Scripts</strong>, <strong>Applications</strong>, <strong>Enrollment Profiles</strong>, <strong>Enrollment Restrictions</strong> or <strong>Status Pages</strong>, with the table already searched to that policy. Greyed out for objects CIPP does not list, such as Apple enrollment profiles.</td><td>true</td></tr></tbody></table>

{% include "../../../../../../.gitbook/includes/feature-request.md" %}
