---
description: >-
  Set up your first baseline in CIPP, check your tenants against it, and decide
  what CIPP corrects for you.
---

# Baselines Setup

A baseline is the configuration you want your tenants to have. CIPP checks every assigned tenant against it twice a day, shows what deviates, and corrects the deviations you allow it to. This guide takes you from an empty install to a first baseline that reports on your tenants, then to one that keeps them aligned.

{% hint style="info" %}
For the full reference to every screen, see the [baselines](../../user-documentation/tenant/baselines/ "mention") section of the user documentation.
{% endhint %}

## Step 1: Turn On Baselines

Baselines is controlled by the **Baselines** flag on the [features.md](../../user-documentation/cipp/settings/features.md "mention") tab of CIPP settings. It is on by default for installs that have no classic Standards templates, so a new install can go straight to **Tenant > Baselines and alerts > Baselines**.

If your install already has Standards templates, Baselines starts switched off. Turning it on hides the classic Standards and Drift pages and stops their scheduled runs, so plan to bring your templates across straight away. [migrating-from-standards.md](../../user-documentation/tenant/baselines/migrating-from-standards.md "mention") walks through it, and your Standards templates are never changed by the migration.

## Step 2: Create Your First Baseline

Until a baseline exists, the Baselines page shows a **Welcome to Baselines** card. Select **Create your first baseline** to open the [template.md](../../user-documentation/tenant/baselines/template.md "mention") editor, then:

1. Give the baseline a name.
2. Under **Assigned Tenants**, choose the tenants or tenant groups it applies to. Assigning **All Tenants** covers every tenant, and **Excluded Tenants** leaves out the ones that need different treatment.
3. In **Stage 1**, select **Add Standards** and pick the standards you want. The catalogue shows each standard's impact on users, so start with the low-impact ones.
4. Fill in any settings a standard asks for.

**Setup Progress** shows when the baseline has everything it needs to be saved: a name, at least one tenant or tenant group, and at least one standard.

You don't have to start from nothing. **Browse the community catalog** on the welcome card, or **Browse Catalog** on the [templates.md](../../user-documentation/tenant/baselines/templates.md "mention") page, imports a ready-made baseline that you then assign and adjust. CyberDrain also publishes baselines through [managed.md](../../user-documentation/tenant/baselines/managed.md "mention").

## Step 3: Save and Run the First Check

Standards arrive with automatic fixing switched off, so your first baseline only reports. Nothing is changed in a tenant until you turn automatic fixing on.

Select **Save Baseline**. After saving you are offered a check of the assigned tenants straight away; otherwise the schedule picks the baseline up within twelve hours. You can also start a check at any time with **Run Baseline Now** on the [templates.md](../../user-documentation/tenant/baselines/templates.md "mention") page.

## Step 4: Review the Results

Open the [alignment.md](../../user-documentation/tenant/baselines/alignment.md "mention") page to see where each tenant differs from the baseline. For each deviation, decide whether the tenant may keep it:

* **Accept Deviation** for a deviation the tenant is allowed to keep. You give a reason, and the tenant counts as aligned until the acceptance expires.
* **Deny & Fix Deviation** for a deviation that should be corrected. CIPP corrects it once, on the next run.
* **Create Tenant Override** where one tenant needs a different setting from the rest of the baseline.

The Baselines page itself summarises the whole fleet, including the tenants that most need attention.

## Step 5: Turn On Automatic Fixing

When the results look right, open the baseline in the editor and turn on **Automatically fix this when the setting drifts** for the standards CIPP should correct. Do it per standard, or for a whole stage with **Set all standards to**. From then on, CIPP corrects those settings on every run, including changes an admin makes by hand in the tenant.

## Step 6: Set Up Alerts

Each standard has its own **Alert on new deviation** and **Alert when remediated** settings. Alerts go to the destinations on the [notifications.md](../../user-documentation/cipp/settings/notifications.md "mention") tab of CIPP settings, unless you give the baseline its own email addresses or webhook under **Alerting** in the editor.

## Next Steps

* Add more stages to roll a baseline out gradually. A tenant moves into a later stage once it meets that stage's graduation conditions, such as time spent in the stage before or an operator's approval. See [template.md](../../user-documentation/tenant/baselines/template.md "mention").
* Use separate baselines for clients with different licences or needs, assigned to tenant groups.
* Keep an eye on the [baselines](../../user-documentation/tenant/baselines/ "mention") overview to see whether your estate is improving over time.
