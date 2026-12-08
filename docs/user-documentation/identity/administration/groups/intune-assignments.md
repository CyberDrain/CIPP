# Intune Assignments

The Intune Assignments tab of the [View Group](group.md) page lists every Intune policy, app, script and enrollment profile assigned to the group, and says whether each one applies or is excluded. Use it to see what adding someone to the group would give them, or to check what a group is used for before you change or delete it.

## Include Groups This Group Is Nested In

Turn on **Include groups this group is nested in** to also list assignments made to the groups this group is a member of. Those rows show the parent group in **Assigned Via**, marked `(parent group)`. Leave it off to see only what is assigned to the group itself.

## How Status Is Worked Out

Policies, apps and profiles come from the Intune data CIPP collects each day, and the note above the table says when it was last collected. Group nesting is checked live. Assignment filters are listed but not evaluated, because whether a filter matches depends on properties of the device at check-in.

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
| Assigned Via | The group itself, or the parent group it is assigned through. Assignments to All users or All devices are not listed for a group.                |
| Excluded Via | The group, or parent group, that excludes it.                                                                                                     |
| Filter       | The assignment filters on the matching assignments, with whether each one includes or excludes.                                                    |
| Type         | The Intune object type or platform, for example `windows10GeneralConfiguration` or `windows10`.                                                    |

An app assigned with more than one intent, for example Required to one group and Uninstall to another, gets a row for each intent.

## Table Actions

<table><thead><tr><th>Action</th><th>Description</th><th data-type="checkbox">Bulk Action Available</th></tr></thead><tbody><tr><td>View policy</td><td>Opens the policy on the CIPP page it is managed from, such as <strong>Configuration Policies</strong>, <strong>Compliance Policies</strong>, <strong>App Policies</strong>, <strong>Scripts</strong>, <strong>Applications</strong>, <strong>Enrollment Profiles</strong>, <strong>Enrollment Restrictions</strong> or <strong>Status Pages</strong>, with the table already searched to that policy. Greyed out for objects CIPP does not list, such as Apple enrollment profiles.</td><td>true</td></tr></tbody></table>

{% include "../../../../../.gitbook/includes/feature-request.md" %}
