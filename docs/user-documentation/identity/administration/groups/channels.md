# Channels

The Channels tab of the [View Group](group.md) page lists the channels in the group's team, and is where you add a channel or delete one. It appears next to the [Team](team.md) tab when the group has a team. The header, the switcher next to the team name and the Actions menu are the same as on the [Team](team.md) tab. Select a channel's name, or its row, to open the [channel page](channel.md), where you manage its members, tabs and settings.

If the group does not have a team, the tab shows **This group does not have a team.** instead of the table.

## Action Buttons

### Add channel

Creates a channel in the team. Greyed out while the team is archived.

| Field                                       | Description                                                                                                                                                    |
| ------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Channel name                                | The name of the new channel. Required.                                                                                                                         |
| Description                                 | An optional description for the channel.                                                                                                                       |
| Channel type                                | **Standard (everyone in the team)**, **Private (chosen team members)** or **Shared (chosen people)**. Defaults to Standard.                                     |
| Channel owner (private and shared channels) | Shown when the type is Private or Shared. Choose the channel's first owner from the team's owners and members. Guests are not listed, because Teams does not let a guest own a channel. A private or shared channel cannot be created without an owner. |

The channel types differ in who is in the channel:

| Type     | Who is in it                                                                                      |
| -------- | ------------------------------------------------------------------------------------------------- |
| Standard | Everyone in the team.                                                                             |
| Private  | Only the people added to it. Choose a team member as its owner, then add more people on its page. |
| Shared   | Only the people added to it. Choose an owner, then add people from the organisation on its page.  |

## Table Details

| Column       | Description                                                                                            |
| ------------ | ------------------------------------------------------------------------------------------------------ |
| Display Name | The channel name. Select it to open the [channel page](channel.md).                                    |
| Type         | Standard, Private or Shared.                                                                           |
| Members      | `Everyone in the team` for a standard channel, or how many people a private or shared channel has.     |
| Owners       | The owners of a private or shared channel. Blank for a standard channel.                               |
| Tabs         | How many tabs the channel has.                                                                         |
| Archived     | `Yes` if the channel is archived, otherwise `No`.                                                      |
| Description  | The channel description.                                                                               |

## Table Actions

<table><thead><tr><th>Action</th><th>Description</th><th data-type="checkbox">Bulk Action Available</th></tr></thead><tbody><tr><td>View channel</td><td>Opens the <a href="channel.md">channel page</a>.</td><td>false</td></tr><tr><td>Delete channel</td><td>Deletes the channel and its conversations. Greyed out for the <strong>General</strong> channel, which Teams does not let you delete.</td><td>true</td></tr></tbody></table>

{% include "../../../../../.gitbook/includes/feature-request.md" %}
