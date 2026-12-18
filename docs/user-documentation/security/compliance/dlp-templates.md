# DLP Policy Templates

DLP policy templates are saved DLP configurations held in CIPP rather than in a tenant, so a policy you have settled on can be deployed to any number of customers without rebuilding it each time. The exception is a policy whose rules use sensitivity labels as conditions, which needs editing for each tenant (see [Sensitivity label conditions](#sensitivity-label-conditions)). Templates get here in three ways: capture one from a live policy with **Create template based on policy** on the DLP Policies page, import one from a community repository, or restore one from a CIPP backup.

## Action Buttons

<details>

<summary>Deploy DLP Policy</summary>

Opens a drawer that creates a DLP policy in one or more tenants from a template or from parameters you supply yourself.

| Field | Description |
| ----- | ----------- |
| Select Tenants | The tenants to create the policy in. At least one is required, and you can pick several to deploy the same policy across a group of customers in one go. |
| Select a template (optional) | Picks a saved DLP policy template. Choosing one fills **Parameters (JSON)** with that template's stored settings, which you can then edit before deploying. |
| Parameters (JSON) | The policy settings as JSON. Required. A worked example is shown in the field until you type into it, covering the policy name, mode, workload locations and a nested `RuleParams` block for the rule created alongside the policy. `Comment` sets the policy's description in Purview; `comments` is only the note shown in CIPP's template list. |

</details>

<details>

<summary>Browse Catalog</summary>

Opens a drawer listing the DLP policy templates published in the community repositories you have configured, so you can bring one into CIPP.

| Field | Description |
| ----- | ----------- |
| Search Templates | Narrows the list by template name, category or repository. |
| Repository | Restricts the list to chosen repositories. Shown once you have more than one repository configured. |
| Category | Restricts the list to chosen categories. Shown once the available templates span more than one category. |
| Card and list view | Switches between template cards and a compact list. |
| All, Not Imported, Imported, Updates | Filters by import state. **Updates** narrows to templates you already imported that have since changed upstream. |
| Select all | Selects every template currently listed, for importing in one go. |
| Force re-import | Imports a template again even when CIPP already holds it, overwriting the copy you have. |
| Import Selected | Imports everything you have ticked. |

Each template also carries its own **Preview** and **Import** buttons, and is chipped **Imported** or **Update Available** so you can see its state at a glance.

{% hint style="info" %}
Be sure to check out [community-repos](../../tools/community-repos/ "mention") for more on setting up repositories.
{% endhint %}

</details>

## What a Template Carries

A template captured from an email, SharePoint or OneDrive policy carries:

* who the policy applies to: the SharePoint sites (by URL), and the sender groups for email and the users or groups whose OneDrive files are covered, including the exceptions to each (by email address, or by directory object ID for a security group that has no email address);
* every rule's conditions and exceptions, such as subject words, sender and recipient domains, sender and recipient groups, message size, file names, the sensitive information types and the sensitivity labels;
* every rule's actions and notifications, including encryption, user overrides, quarantine, redirection, incident reports, alerts and the severity.

Settings that hold Microsoft's own default are left out of a captured template, except whether the rule is turned off, whether it blocks access and for whom, and the severity: those are kept so that deploying the template puts them back. Teams and device locations are saved with who they apply to by sign-in name or email address, as described in [Teams and Device Policies](#teams-and-device-policies). On-premises scanner, third-party app and Power BI locations and alert settings are saved as Purview shows them, but CIPP does not copy them completely, so a template that holds them is a partial copy. Adaptive scopes, admin unit scopes and SharePoint's per-domain and per-user blocks are not carried. What a template carries for a device policy's rules is described in [Teams and Device Policies](#teams-and-device-policies), and for a Copilot policy in [Copilot Policies](#copilot-policies). **Stop processing more rules** is not carried either: the order of rules is set in each tenant, so the same setting could stop different rules there.

### Complete and Partial Templates

**Create template based on policy** reads the current policy and rules from the selected tenant. CIPP saves a complete template when it can verify and copy everything the policy holds. The message shown after the capture says whether the template is complete or partial, and for a partial one it names what CIPP does not copy completely. A capture is partial when:

* the policy covers the on-premises scanner, third-party apps, Power BI, browsers, enterprise apps or networks, or on-premises Exchange or SharePoint;
* the policy covers Copilot: Purview also gives such a policy a category and a summary of who it covers, which CIPP does not copy, so a Copilot capture is always partial;
* the policy uses adaptive scopes or admin unit scopes;
* Purview shows a SharePoint site or a OneDrive account in the policy by its name instead of its address, or a Teams or device user or group without its sign-in name or email address;
* a rule uses **Stop processing more rules**, alert settings, a start or expiry date, a classifier other than a sensitive information type (a trainable classifier, for example, also inside a group of conditions or advanced conditions), SharePoint's per-domain or per-user blocks, or any other setting CIPP does not copy.

Only a template CIPP captured itself, and that has not been changed since, is a complete copy. Every other template is partial: one sent through CIPP's API, one imported from a community repository (even when it was published from a complete template) and one restored from an uploaded backup file. A template restored from one of this CIPP's own saved backups keeps its complete copy. A complete template that is changed or rewritten in any way after the capture is partial from then on. To get a complete copy again, capture the template from the policy again. What a complete template changes is described in [Checking and Repairing a Policy](#checking-and-repairing-a-policy).

Some settings name objects that belong to the tenant the template was captured from. CIPP deploys them as captured and does not look for an equivalent in the destination tenant:

* **Encryption templates.** The built-in **Encrypt** and **Do Not Forward** templates exist in every tenant. Any other encryption template comes from a sensitivity label and only exists in its own tenant.
* **Sensitivity labels** used as conditions (see [Sensitivity label conditions](#sensitivity-label-conditions)).
* **Users, groups and sites.** Email addresses, site URLs and the directory object IDs of security groups without an email address are deployed as written, so they must exist in the destination tenant. An object ID only ever exists in its own tenant. A newly created group can take a few minutes before Microsoft accepts it in a policy.

Sensitive information types in a rule's conditions are deployed by name, so a custom type deploys to any tenant that has a type with the same name. A rule built with advanced conditions keeps its types exactly as captured, so a custom type there still points at the tenant the template came from.

A template saved before sites were stored by URL names each site by its title. It still checks and deploys against a policy that already has those sites. To deploy it to a tenant that does not have the policy yet, create the template again from the policy.

## Checking and Repairing a Policy

The DLP Compliance Policy Template standard and baseline compare the policy with its template. For a partial template:

* The settings and locations earlier versions of CIPP checked are compared on both sides, so a notification, incident report or exception someone adds to a rule is reported as drift. A setting the template leaves out counts as Microsoft's default.
* The settings added in this version (encryption, the user override, the people a policy applies to, and the newer conditions and exceptions) are compared where the template states them.
* A rule someone added to the policy is not reported.

A complete template owns the whole policy, so every setting, person, group, location and rule CIPP copies is compared on both sides. A rule someone added to the policy is reported as present where the template has none, and a template rule Microsoft is still deleting is reported as pending deletion. A setting CIPP knows it cannot copy that someone turns on in Purview, such as **Stop processing more rules**, a rule's start or expiry date, SharePoint's per-domain or per-user blocks, a Teams or device location, an adaptive scope or alert settings, is reported too. A setting Microsoft adds to Purview that CIPP does not know yet is not reported.

A policy or rule description, like the notification texts, counts as different when only its capital letters differ.

Deploying a template writes only the policy settings and the rules that differ from it. A policy that already matches is left untouched, and the result says nothing was written.

Deploying a partial template, with **Deploy DLP Policy** or by remediation, applies what the template states, adds the locations and sites the policy lacks, and puts back whether a rule is turned off, whether it blocks access and for whom, and its severity when the template leaves them out. It never clears a setting or removes a location, site, person or rule the template does not state.

Remediating from a complete template through the standard or a baseline repairs the policy to match it exactly:

* A rule setting the template does not have is set back to Microsoft's default, or cleared when it has none. A setting that only applies while another one is on, such as how people are notified when the notifications are turned off, is left out together with it.
* A policy description, sender group or sharer list the template does not have is cleared. The policy's mode is never cleared.
* A location or site the template does not have is removed, and a policy moves between all sites and specific sites in a single change.

**Deploy DLP Policy** always deploys a template as partial, because its settings can be edited in the drawer before deploying, so a deploy from the drawer never clears or removes anything.

No deploy deletes a rule or a policy. When a complete template meets a rule someone added to the policy, remediation first repairs the template's own rules, then leaves the added rule in place and reports it as a failure, naming the rule, at every check. Delete the rule in Purview, or capture the template again from the policy if the rule should stay.

A setting CIPP cannot copy is handled the same way: remediation repairs everything else, leaves the setting as it is and reports it as a failure, naming the setting. Turn the setting off in Purview. Capturing the template again from a policy that has the setting gives a partial template.

Remediation changes the policy first, including any location it removes, and then the rules. If Microsoft refuses a rule after that, the repair is left half done: the result names what was written, and the next run continues the repair.

When remediation clears a sender or recipient condition (**sender is**, **sender is a member of**, **recipient is a member of**, or an exception for one of them), CIPP reads the rule back once, because Purview can accept the change without making it. If Purview still shows the condition or CIPP cannot verify the change, the result reports a failure for that rule and continues applying the template.

When remediation cannot change the drift (only settings a partial template does not state, a rule someone added, a setting CIPP cannot copy, or a policy or template rule pending deletion), it writes nothing. A baseline then marks the check as an error and logs the differences, and the standard keeps reporting the drift. Remove such a setting in Purview, or add it to the template.

CIPP refuses some deployments before writing any changes.

* **A rule changed to advanced conditions.** Purview cannot change a rule back from advanced conditions to the template's conditions. Delete that rule in Purview and deploy the template again.
* **A rule name used by another policy.** Rule names are unique in a tenant. Rename the rule in the template or in the other policy.
* **A policy pending deletion.** Wait until Microsoft has removed it, then deploy again.
* **A template rule pending deletion.** Someone deleted the rule in Purview and Microsoft is still removing it. Wait until it is gone, then deploy again so the rule is created afresh.
* **A complete template would remove every location, or remove a SharePoint site or OneDrive account that Purview identified by name alone.** Check the template's locations and confirm the sites and accounts in Purview.
* **Purview may ignore clearing a recipient condition when the rule keeps no other condition.** Review the rule's conditions in Purview.
* **A Copilot policy whose location or people differ from the template's, a Copilot template with no location, or a Copilot location CIPP cannot read for the tenant.** See [Copilot Policies](#copilot-policies).

Microsoft does not let a location hold **All** together with specific sites or accounts. A partial template never removes a location, so it cannot move an existing policy from all sites to specific sites, or back: Microsoft refuses the change and nothing is written. Change the policy's locations in Purview, then deploy, or use a complete template through remediation.

When Microsoft refuses part of a deploy for another reason, the result names what failed and what was written before it. The policy and any rules written before that point stay as deployed, so a new policy whose first rule is refused is left without rules: correct the template and deploy again, or delete the policy.

## Teams and Device Policies

A template captured from a Teams or device policy keeps who the policy applies to: everyone, or specific users and groups by sign-in name or email address, with any exceptions. When Purview shows a Teams or device user or group without a sign-in name or email address, the template keeps all of its Teams and device lists as Purview shows them. A template that applies to everyone can be deployed to any tenant. One that names users or groups is meant for the tenant it was captured from, or for a tenant where the same sign-in names and email addresses exist. If you change the scope with per-tenant values, use the names Purview shows in each tenant so that the template can still match those users and groups.

A template named like a Teams or device policy that already exists adds the users, groups and exceptions it names that the policy lacks, by sign-in name or email address, including the first exception and the first user or group of a location the policy does not cover yet. A complete template used through remediation also removes the users, groups and exceptions it does not have; a partial template reports them and leaves them in place. A Teams location, device location or list of exceptions that the policy has and the template does not hold at all is never removed: remediation repairs the rest of the policy and reports that location as not repaired. Microsoft does not let a Teams or device location apply to everyone and to named users or groups at once, so when a partial template would switch an existing policy from one to the other, Microsoft refuses the change, nothing is written and the result shows Microsoft's answer. Change who the policy applies to in Purview, then deploy the template. A complete template used through remediation makes the switch in one update, adding everyone or the named users and groups and removing what they replace. If Purview does not return enough information to verify a user or group on the policy, check the scope in Purview and try again.

The capture marks a template whose Teams and device lists it stored by sign-in name or email address, and only a marked template whose lists are unchanged is checked and deployed by those names. A Teams or device template saved before CIPP stored sign-in names holds display names and group aliases, and a template whose Teams or device users, groups or exceptions were edited after the capture loses its mark. Both keep working as before: the check compares them with the names Purview shows, and deploying them adds a missing user or group by the name the template holds. Capture the policy again to store sign-in names.

A template captured from a device policy carries each rule's device actions: what the rule audits or blocks on a device, such as printing, copying to removable storage, copying to a network share or uploading to a group of sensitive service domains, and the notification the device shows to the user. Deploying the template creates the rules with those actions, and the check compares them whenever the template states them, so a rule that lost its actions is reported and remediation puts them back. A complete template with a device location also clears, through remediation, the device actions and the notification a rule has and the template does not. Browser restrictions on device rules and the device groups the Purview portal adds to a device policy are not carried.

A device action that audits or blocks uploads to a group of sensitive service domains names that group by its ID in the tenant the template was captured from. Before you deploy the template to another tenant, find or create the matching group in that tenant's endpoint DLP settings in Purview, and replace the ID in the template with that group's ID.

A device template saved before CIPP copied device actions holds none, so the check does not compare them and deploying it creates rules without them. Capture such a template again from the policy before you use it.

A device policy applies only to devices onboarded to Microsoft Purview.

## Copilot Policies

A template captured from a Copilot policy, such as Microsoft's own **Default DLP policy - Protect sensitive M365 Copilot interactions**, carries the Copilot location, who the policy applies to (everyone, or specific users and groups, with any exceptions), that the policy acts on Copilot interactions, and each rule's Copilot actions: stopping Copilot from processing a prompt or content, and blocking its web searches. Deploying it to a tenant that does not have the policy creates the policy with its location and its actions, and the check reports a rule that has lost its action as drift. A rule action the template does not hold, such as a web search block someone added to the policy, is left alone and not reported.

A Copilot policy restricted to administrative units is a partial copy without its location, enforcement plane or rule actions, because CIPP does not copy administrative units. A template that applies to everyone can be deployed to any tenant. One that names users or groups belongs to its own tenant: users are kept by sign-in name and groups by directory object ID, which only exist in the tenant the template came from, so deploy such a template only to that tenant.

A template named like a Copilot policy that already exists, including Microsoft's default Copilot policy, keeps that policy's rules in line with the template. It does not change who the policy applies to. When the policy's location or the people it covers differ from the template, for example because someone changed the policy, it is restricted to administrative units, or it was created without a location by an earlier version of CIPP, the check reports drift that remediation cannot fix and the deploy writes nothing. Remove the policy in Purview, wait until Microsoft has deleted it, and deploy the template again. Microsoft states that updates to a Copilot DLP policy can take up to four hours to take effect.

When a template states a Copilot location that CIPP cannot read for the tenant (it is not valid, or a variable in it has no value), the deploy writes nothing. Check the template and its variables.

A Copilot template saved before CIPP copied these settings has no location. The check reports "the template has no location; capture it again", and neither remediation nor **Deploy DLP Policy** writes anything to the existing policy. Capture the template again from the policy before you use it: deploying it to a tenant that does not have the policy would create a policy that applies nowhere, and the check does not flag a policy created that way while the template is the old one.

## Per-Tenant Values

A template can hold CIPP custom variables, so one template serves many tenants that each need their own values: a different alert mailbox, a different list of trusted domains, or test mode on one tenant and enforcement on another. Give each variable a value on [global-variables.md](../../tenant/administration/tenants/global-variables.md "mention"), on a tenant group, or in each tenant's [#custom-variables](../../tenant/manage/edit.md#custom-variables "mention"). Deploying the template and checking it both use the tenant's own value, so a policy deployed from a template with variables checks as Compliant until something really changes.

A variable can stand in any text of the template: the policy name, its description (`Comment`), its mode, the locations, the people and groups a policy applies to and their exceptions, sender and recipient addresses and domains, the notification and incident report addresses and texts, and the values inside advanced conditions.

A template captured from a policy holds that tenant's actual values. To reuse it with variables, edit the template JSON in your community repository, then import it with **Browse Catalog**. You can also enter JSON with variables directly in **Deploy DLP Policy** for a one-time deployment.

### Mode

Write the mode as a variable, for example `"Mode": "%dlpmode%"`, and give the variable the value `Enable`, `TestWithNotifications`, `TestWithoutNotifications` or `Disable`. A global value sets the mode for every tenant, and a tenant group's or a tenant's own value overrides it. When the variable has no value for a tenant, has a value that is not one of the four modes, or gives a list, CIPP refuses the deploy before anything is written and the check reports an error instead of a result.

### Names

A variable in the policy name or in a rule name must give one piece of text. When it gives a list or an empty value for a tenant, CIPP refuses the deploy before anything is written and the check reports an error. Rule names must also remain distinct after CIPP fills in variables.

### Settings that are true or false, or a number

Use a variable of the **Boolean** type for a setting that is true or false, such as `BlockAccess`, and the **Integer** type for a number. A **String** variable holding `true` is sent as text, and the check can then report a difference on every run.

### Lists

Use a variable of the **List** type for several values. Each entry of the list variable becomes an entry of the list it stands in, next to any entries written in the template, in advanced conditions too. For example, with `dlptrusteddomains` holding `["contoso.com","fabrikam.com"]`, the condition `{"ConditionName":"RecipientDomainIs","Value":["%dlptrusteddomains%"]}` is sent as two domains. Inside a longer text, the entries are joined with a comma and a space. A list variable must not fill on its own a setting that takes one value, such as a description, a notification text or a severity level: it is sent as a list, which Microsoft refuses.

Do not use a **Collection** or **JSON** variable for several values. A Collection variable repeats or removes the whole object around it, which in a DLP template means whole rules or conditions. CIPP refuses the deploy, and the check reports an error, when a variable changes the number of rules or advanced conditions, empties a whole rule, or leaves an advanced condition or another setting written as JSON that is no longer valid JSON.

Give a list variable at least one entry. CIPP refuses the deploy before anything is written, and the check reports an error, when a setting that holds a variable says nothing once the variables are filled in: a list that ends up empty, a location that resolves to no usable location, an empty text, or a setting written as JSON whose entries all end up empty or false. A value list inside an advanced condition that ends up empty is refused too. A list that also holds entries written in the template keeps those entries when the variable beside them is empty. Leaving out a list can drop the restriction it states: an empty list of sender groups would apply the policy to every mailbox, and an empty list of blocked domains could block mail to every outside domain.

### A variable the tenant does not have

Set every variable for every tenant the template goes to before you deploy. A variable with no value at the tenant, its groups or globally is sent exactly as written, as in every other CIPP template. There are three exceptions. The mode, and a setting written as JSON that is only the variable (such as `AdvancedRule` or `ModifySubject`), are refused before anything is written, and the check reports an error. A SharePoint site location is refused by the deploy, because CIPP reads it as a site title it cannot find; the check reports the policy as missing, not as an error.

Where Microsoft expects an address or a domain it refuses the rule, so a new policy is left without that rule and the check reports the rule as missing. In free text, such as the description, a notification or a policy tip, the variable's name appears as typed and the check reports the policy as Compliant, because the policy holds exactly what the template gives. A misspelt variable name behaves the same way. After the first deploy to a tenant, read the deployed texts to confirm every variable was filled in.

### Microsoft's own placeholders

Microsoft's notification placeholders include `%%AppliedActions%%`, `%%ContentURL%%`, `%%MatchedConditions%%`, `%%BlockedMessageInfo%%`, `%%FileName%%` and `%%PolicyName%%`. CIPP recognises placeholders written directly in the template in any combination of capital and small letters and preserves them even when a custom variable has the same name. When a variable supplies the notification text, CIPP can still replace a placeholder within that text if a custom variable shares the placeholder's name.

Use a separator when a variable named like a placeholder sits between two other variables. In `%client%%policyname%%env%`, CIPP reads the middle as Microsoft's placeholder and fills in none of the three.

## Sensitivity Label Conditions

DLP rules refer to sensitivity labels by GUID, and each tenant's labels have their own GUIDs, even where the label names match. CIPP saves and deploys a template's rule conditions exactly as they were captured, so a rule that uses a sensitivity label as a condition still points at the label in the tenant the template came from. The same applies when the template is deployed through the DLP Compliance Policy Template standard.

To deploy a template like this to another tenant:

1. Open **Deploy DLP Policy**, select one destination tenant, and pick the template.
2. On [labels.md](labels.md "mention"), select that tenant and open **More Info** on each label the rule uses. The **Guid** field holds the label's GUID in that tenant.
3. In **Parameters (JSON)**, replace each source-tenant label GUID with the matching GUID from step 2, then deploy.

Repeat for each tenant, because the GUIDs differ every time. For the same reason, a template with label conditions is not suited to deploying across several tenants in one go or through a standard.

## Table Details

| Column | Description |
| -------- | -------------------------------------------------------------------------------------------------------- |
| Name     | The template name, taken from the policy it was captured from or the name in the JSON it was authored with. |
| Comments | The description saved with the template.                                                                  |
| Mode     | The enforcement mode the policy will be created in.                                                        |
| GUID     | CIPP's identifier for the template. Quote it when raising a support request about a specific template.      |

**More Info** on a template says whether it is a complete or a partial copy of the policy and, in short, what deploying it does: a baseline or standard repairing a policy from a complete template can clear settings and remove Exchange, SharePoint and OneDrive locations; **Deploy DLP Policy** and a partial template only add and change, except that a rule which leaves out whether it is off, whether it blocks access and for whom, or its severity gets Microsoft's default for those. The full rules are in [Complete and Partial Templates](#complete-and-partial-templates) and [Checking and Repairing a Policy](#checking-and-repairing-a-policy). More Info also lists the locations and exceptions the template holds, who it applies to, and its rules, shown as on the DLP Policies page.

{% hint style="info" %}
A DLP policy that is pending deletion cannot be saved as a template, because the snapshot would not be deployable. Capturing one is rejected with an explanatory message rather than storing a broken template.
{% endhint %}

## Table Actions

<table><thead><tr><th>Action</th><th>Description</th><th data-type="checkbox">Bulk Action Available</th></tr></thead><tbody><tr><td>Save to GitHub</td><td>Publishes the selected template to a repository you have write access to, prompting for the repository and a commit message. Greyed out unless the GitHub integration is enabled.</td><td>true</td></tr><tr><td>Delete Template</td><td>Removes the selected template from CIPP. Policies already deployed from it are unaffected.</td><td>true</td></tr><tr><td>More Info</td><td>Opens the Extended Info flyout with the full details for the selected row.</td><td>false</td></tr></tbody></table>

## Licences

Microsoft's licence terms require an extra service plan for two DLP locations. CIPP checks these two, and nothing else, on each tenant:

| The template covers | Microsoft's licence terms require | Included in, for example |
| ------------------- | --------------------------------- | ------------------------ |
| Teams chat and channel messages | Microsoft Purview Data Loss Prevention for Teams (the Microsoft Communications DLP service plan) | Microsoft 365 E5, Microsoft Purview Suite for Business Premium |
| Devices | Microsoft Purview Endpoint Data Loss Prevention (the Microsoft Endpoint DLP service plan) | Microsoft 365 E5, Microsoft Purview Suite for Business Premium |

A template that covers both needs both, and a location given as a custom variable counts as that location. Email, SharePoint, OneDrive and Copilot templates are not checked.

* **In a baseline**, the template reads **Skipped - No License** on a tenant without the plan. Nothing is deployed or changed in that tenant, and the template is left out of the tenant's alignment score. A policy already in the tenant stays as it is. **Remediate Now** still deploys the template, so you can deploy it on purpose.
* **With Deploy DLP Policy**, CIPP attempts deployment regardless of licensing. After a successful deployment or when the existing policy already matches, the tenant's result includes a warning if the required licence is missing or CIPP could not check it. A Microsoft built-in policy keeps its skip result.

Keep Teams and device locations in templates of their own, as Microsoft's own default policies do, so that your email and file templates still deploy to tenants without the plan.

The check is per tenant, while Microsoft licenses per user: one seat of the plan anywhere in the tenant is enough for the template to deploy, but Microsoft's terms require the licence for each user the policy protects. A plan Microsoft is still setting up, for example straight after a purchase, already counts as present. CIPP reads the tenant's service plans from the same licence information it uses for its other licence checks.

Copilot is not checked, because Microsoft names no service plan for it. Microsoft's Purview service description lists DLP that keeps Copilot from processing files and emails as not included in Microsoft 365 Business Basic, Standard or Premium, and included in Microsoft 365 E5 and the Microsoft Purview Suite. DLP for Copilot prompts is available to every Copilot user.

{% include "../../../../.gitbook/includes/feature-request.md" %}
