# Scheduler

The task scheduler runs CIPP functionality on a schedule and delivers the results to your PSA, a webhook, email, or a push notification on your own devices.

Tasks can run once, or repeat every day, 7 days, 30 days, or year.

{% hint style="warning" %}
Scheduling a task in the past makes it run at the next interval the scheduler runs.
{% endhint %}

The scheduler operates on 15-minute intervals, and no other cadence is available. A task created through the API for 10:10 runs at 10:15. A recurring task returns to a planned state immediately after it executes.

A banner above the table counts down to the next scheduler run, shows the time it is due, and reports how many tasks that run will pick up. A task whose scheduled time has already passed stays **Planned** until that run, so a time in the recent past is not a sign the task has failed.

The count covers the tasks currently listed, so it follows the **Show System Jobs** toggle: with system jobs hidden it counts only your own tasks. Tasks in a stuck state that the scheduler recovers on its own are not included.

A second count appears whenever tasks are already being worked on. Once the scheduler picks a task up it leaves **Planned** and stops being due, so it moves out of the due count and is reported as in progress until it finishes. A task shown as **Pending** has therefore already been claimed rather than being sat waiting for the next run.

## Action Buttons

<details>

<summary>Show System Jobs</summary>

Reveals the tasks CIPP schedules for itself alongside your own and becomes **Hide System Jobs** once shown. These are hidden by default because they are numerous and rarely need attention.

</details>

<details>

<summary>Add Task</summary>

Opens the **Add Task** drawer, which builds a scheduled task without leaving this page. The same drawer is reused for **Edit Job** and **Clone Job**, retitled accordingly.

Every task needs a tenant, a name, and a command. The rest depends on which of the two task types you pick.

| Field                  | Description                                                                                                                                          |
| ---------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------- |
| Select a Tenant        | The tenant the task runs against. All Tenants and tenant groups are both selectable, so one task can cover a whole estate.                           |
| Task Name              | The name the task appears under in the table.                                                                                                        |
| Post Execution Actions | Where the results go once the task has run. Choose any combination of Webhook, Email, PSA and Push (notify me), or none to leave the results on the task itself. Push sends a notification to the devices you registered under [user-settings.md](../../shared-features/menu-bar/user-settings.md "mention"); it goes to you, the person creating the task, not to a tenant-wide channel. The option is only offered, and the task only saves with it, once you have registered at least one device. |
| PSA Ticket Strategy    | How many tickets the task raises. Only shown once PSA is among the post execution actions.                                                           |
| HaloPSA Ticket         | An existing HaloPSA ticket to add the task's results to as a note, instead of raising a new ticket. Only shown once PSA is among the post execution actions and the HaloPSA integration is enabled. |
| Reference              | An optional note identifying the task. It is also added to the title of any notification the task sends, which makes it useful for routing in a PSA. |

**PSA Ticket Strategy** overrides the HaloPSA **Link Tickets to affected Users** toggle for this task alone, which is useful for a task with a wide result set, such as a list of users without MFA, where the number of tickets raised matters.

| Option                             | Description                                                   |
| ---------------------------------- | ------------------------------------------------------------- |
| One ticket per affected user       | Raises a separate ticket for each user in the task's results. |
| One consolidated ticket per tenant | Raises a single ticket per tenant listing every result.       |

Whichever option matches the current HaloPSA integration setting is labelled as the integration default, so you can see what the task would do before changing it.

{% hint style="info" %}
The field always holds one of the two options rather than an inherited setting. Selecting PSA and saving therefore fixes a strategy on the task even if you never opened the dropdown, and that strategy stays with the task afterwards regardless of how the integration setting is later changed.
{% endhint %}

{% hint style="info" %}
If the ticket entered in **HaloPSA Ticket** is closed or can no longer be found, CIPP raises a new ticket instead of adding a note to it. A ticket assigned to another agent counts as not found unless the agent the HaloPSA API application logs in as can view and edit other agents' tickets; see [HaloPSA](../../cipp/integrations/halopsa.md).
{% endhint %}

A pair of buttons then selects the task type:

**Scheduled Task** runs on a clock. A **Schedule Configuration** section asks for a **Start Date** and a **Recurrence** of Once, or every 1, 7, 14, 21, 30, or 365 days. The recurrence field also accepts a value you type yourself for intervals outside that list.

**Triggered Task** runs in response to a change in the tenant rather than on a fixed schedule. A **Trigger Configuration** section defines what to watch:

| Field                        | Description                                                                                               |
| ---------------------------- | --------------------------------------------------------------------------------------------------------- |
| Trigger Type                 | The kind of trigger. Delta Query is currently the only option, which watches Microsoft Graph for changes. |
| Resource Type                | What to watch, such as Users, Groups, Devices, Applications, Service Principals, or Directory Roles.      |
| Event Type                   | Which change fires the task: Resource Created, Resource Updated, or Resource Deleted.                     |
| Filter Specific Resources    | Optional conditions narrowing which resources count, each a property, an operator, and a value.           |
| Attributes to Monitor        | Restricts an update trigger to changes affecting particular attributes.                                   |
| Execute Command Per Resource | Runs the command once for each matching resource rather than once for the batch.                          |
| Execution Mode               | How the command is executed against the matched resources.                                                |
| Check Frequency              | How often CIPP checks for changes: every 15 or 30 minutes, or every 1, 4, 12, or 24 hours.                |

In a triggered task's command parameters, a value written as a property name between percent signs, such as `%id%`, is replaced with that property of the matched resource, and `%triggerdata%` passes the whole matched resource. Every parameter written this way is replaced. When the command runs once for the batch, it receives the values from every matched resource.

Both task types then share a **Command & Parameters** section. Choose a command from the list, and the drawer renders the fields that command takes so you can fill them in directly. A refresh control beside the picker re-reads the available commands. The task is not saved while a field shows an error. On a new task, a switch left off is not sent, so the command uses its own default. A switch marked with * is required and is sent also when it is off. To turn an optional switch off explicitly, set it to `false` in the advanced parameters.

A task can only be saved with a command from this list, whether it is created here or through the API; alerts and Report Builder schedules are set up on their own pages. A Template Library task also needs the Template Library permission, and its repository must be one of the instance's community repositories. Some commands in the list, such as those that read keys or passwords, are reserved for CIPP: saving a task with one shows a message that the command cannot be saved as a scheduled task. Tasks CIPP creates for its own jobs, such as drift remediation, user onboarding, or JIT admin expiry, run commands that are not on the list: they keep running on their schedule and can still be run now or deleted, but an edit or a clone of one cannot be saved.

Where a command takes something the form cannot render, **Use advanced parameters** replaces the generated fields with an **Advanced Parameters (JSON Input)** box for supplying the parameters as JSON.

Unless the task is for All Tenants, a different tenant named in the parameters is replaced with the tenant the task runs for, and the logbook records it. A task for a tenant group runs once for each tenant in the group. A task that has no tenant does not run: it is marked as failed until it is edited and given one, and **Run Now** on it shows a message asking you to edit the task and choose a tenant, a tenant group, or All Tenants.

While a task for one customer tenant runs, a request its command makes for no tenant, or for another tenant, fails with a message.

Each section shows a one-line summary of its current settings in its header, so a collapsed drawer still reads as a complete description of the task.

</details>

## Filters

| Filter    | Shows                                                |
| --------- | ---------------------------------------------------- |
| Running   | Tasks that are currently running.                    |
| Planned   | Tasks that are waiting for their next scheduled run. |
| Failed    | Tasks whose most recent run failed.                  |
| Completed | Tasks whose most recent run completed successfully.  |

## Table Details

Preset filters above the table narrow the list to tasks that are **Running**, **Planned**, **Failed**, or **Completed**.

| Column         | Description                                                                                   |
| -------------- | --------------------------------------------------------------------------------------------- |
| Executed Time  | The relative time since the task last ran.                                                    |
| Task State     | Whether the task is Planned, Running, Completed, Failed, or Failed - Planned.                 |
| Tenant         | The tenant the task runs against.                                                             |
| Name           | The task's name.                                                                              |
| Scheduled Time | The relative time since the task ran, or until it is next due to run.                         |
| Command        | The command the task executes.                                                                |
| Parameters     | The parameters passed to that command.                                                        |
| Post Execution | Where the results are delivered after the task runs.                                          |
| Reference      | The reference recorded against the task, used to identify it in logging and delivered output. |
| Psa Ticket Id  | The HaloPSA ticket the task's results are added to, when one was given instead of raising a new ticket. |
| Recurrence     | How often the task repeats.                                                                   |
| Results        | The results of the most recent execution.                                                     |

{% hint style="info" %}
A recurring task that fails keeps its schedule rather than stopping. It is listed as **Failed - Planned**, which leaves the failure visible while the task stays due to run again at its next interval. A task set to run once is listed as **Failed** and does not run again.

A task scoped to a tenant group that resolves to no tenants records **No tenants in scope for this task.** in its results, then moves on to its next scheduled run. Nothing is executed against any tenant, and this is not counted as a failure.
{% endhint %}

## Table Actions

<table><thead><tr><th>Action</th><th>Description</th><th data-type="checkbox">Bulk Action Available</th></tr></thead><tbody><tr><td>View Task Details</td><td>Opens the full read-only <a data-mention href="task.md">task.md</a> page for the task.</td><td>false</td></tr><tr><td>Run Now</td><td>Queues the task to run at the next quarter hour rather than waiting for its schedule.</td><td>true</td></tr><tr><td>Edit Job</td><td>Opens the Add Task drawer with the task loaded for editing. An alert opens on its own alert page instead.</td><td>true</td></tr><tr><td>Clone Job</td><td>Opens the Add Task drawer with a copy of the task, ready to adjust and save as a new one. An alert opens as a copy on the alert page instead.</td><td>true</td></tr><tr><td>Delete Job</td><td>Removes the task from the schedule.</td><td>true</td></tr><tr><td>More Info</td><td>Opens the Extended Info flyout with the full details for the selected row.</td><td>false</td></tr></tbody></table>

{% hint style="info" %}
The actions available depend on your permissions. Viewing task details requires read access to the scheduler; running, editing, cloning, and deleting all require read and write access, and are hidden otherwise. Editing or cloning an alert also requires read and write access to alerts.
{% endhint %}

## Task Details

The flyout shows the full picture for a single task.

### Action Buttons

<details>

<summary>View Logs</summary>

Opens a further flyout showing the logbook entries recorded for this task.

</details>

<details>

<summary>Actions</summary>

The same set of actions available on the table row: Run Now, Edit Job, Clone Job, and Delete Job.

</details>

### Sections

| Section               | Description                                                                                                                                                              |
| --------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| Details               | The task's top-level information, including its state, the command being run, and the tenant it targets. A refresh control re-reads the task without reloading the page. |
| Trigger Configuration | How and when the task fires.                                                                                                                                             |
| Task Parameters       | The parameters passed to the task's command.                                                                                                                             |
| Execution Results     | The history of the task's executions, with a count of how many entries are shown against the total and a search box for narrowing a long history.                        |

{% include "../../../../.gitbook/includes/feature-request.md" %}
