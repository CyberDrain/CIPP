---
description: Auto-labeling policies saved as templates
hidden: true
noIndex: true
---

# Auto-labeling Policy Templates

An auto-labeling policy template holds an auto-labeling policy in CIPP rather than in a tenant: the policy's name, the label it applies, the rules that find the content, and the settings around them. Templates get here in two ways: capture one from a live policy with **Create template based on policy** on the Auto-labeling Policies page, or paste one as JSON with **Add Template from JSON**.

A template holds no mode. When a template is deployed to a tenant, the policy is always created in simulation mode. CIPP does not start the simulation: start it from the Purview portal, and turn the policy on for each tenant after reviewing what it found. A capture says which mode the source policy was in, so you know what you are looking at.

## Action Buttons

<details>

<summary>Add Template from JSON</summary>

Saves a template you wrote by hand. Nothing is read from a tenant.

| Field | Description |
| ----- | ----------- |
| Template (JSON) | The template as JSON. Required. The fields are listed below. |

</details>

## What a template holds

| Part | How it is held |
| ---- | -------------- |
| Name | The name of the policy. One template describes one policy, and a policy is recognised by its name. |
| Comment | The policy's comment, when it has one. |
| ApplySensitivityLabel | The label to apply, by display name, with `ParentDisplayName` for a sublabel. Labels are held by name rather than by the tenant's label ID, so the template means the same label in any tenant. |
| Locations | `ExchangeLocation`, `SharePointLocation` and `OneDriveLocation`, each either `["All"]` or left out (see below). |
| Overwrite setting | `OverwriteLabel` and `ApplySensitivityLabelOverwriteWorkloads`, as a pair (see below). |
| Rules | One entry per rule: `Name`, `Workload` (`Exchange`, `SharePoint` or `OneDriveForBusiness`), `Disabled` (`true` or `false`; a capture always states it, so a deploy and a baseline also hold a rule on that is on in the source), and `AdvancedRule`, the rule's condition. |

### Locations

A template holds All of a location or nothing for it:

- **All.** Kept only when the source policy covers all of that location with nothing narrowing it: no exceptions, adaptive scopes, sender or shared-by filters or administrative units.
- **Left out.** For everything else, including named sites and accounts. Such a template can update an existing policy of the same name but cannot create one. When it is saved, CIPP says which locations it left out and why.

Named sites and accounts are never copied, because they differ in every tenant. Values inside a rule's condition are copied as they are: see Rules below.

A template with a rule for a workload it holds no location for is saved too. CIPP says it can only update an existing policy of that name, because a policy cannot be created with a rule for a workload it does not cover.

### The overwrite setting

Microsoft accepts only the two overwrite settings the Purview portal makes:

| Portal setting | OverwriteLabel | ApplySensitivityLabelOverwriteWorkloads |
| -------------- | -------------- | --------------------------------------- |
| All locations: replace lower-priority labels everywhere, including labels people chose | `false` | `Exchange, SharePoint, OneDriveForBusiness` |
| Emails only: replace lower-priority labels on email, including labels people chose | `true` | `Exchange` (needs an Exchange location) |

Leave both out to keep Microsoft's default, which replaces only lower-priority labels that were applied automatically. CIPP writes the workloads in Microsoft's order whatever order you give them.

### Rules

Each rule applies to one workload, and a rule name is unique across the whole tenant. The Purview portal names the rules it makes by adding `-SPO`, `-ODB` or `-EXO` to the name you typed, and a capture keeps those names exactly.

The condition is held as the rule's `AdvancedRule`, a JSON object with a `Condition`. It carries everything the portal can build: information types, trainable classifiers, groups of them, And, Or and Not, and document conditions.

- **Information types** are held by name. A capture drops each type's ID, because Microsoft finds the type by its name, so a template can be used in any tenant. A capture also drops the minimum and maximum confidence where a confidence level is set, because Microsoft no longer uses them.
- **Trainable classifiers** keep their name and ID exactly. Microsoft does not check a classifier's name, so the ID is required. The result names each classifier a template uses, because a tenant needs the classifier to deploy the template.

## Capturing a policy

**Create template based on policy** reads the policy, its rules and the tenant's labels again before saving, so the template matches the policy as it is now. The answer says:

- what mode the source policy was in, and that a deploy always creates the policy in simulation;
- which locations were left out, and that the template can then only update a policy of the same name;
- which trainable classifiers the template needs;
- which other conditions the rules use (such as a sender, a domain, a group or a document author), once each. Their values are copied as they are and can name one tenant's people, groups or domains, so check they make sense in other tenants before deploying.

A capture is refused, and nothing is saved, when:

- the policy is being deleted;
- the label it applies is missing from the tenant, is being deleted, or is a label group;
- the policy's overwrite setting is not one of the two above.

Microsoft leaves a malformed rule out when it lists a policy's rules and names it only in a warning, so a capture cannot see such a rule.

If another template already describes a policy with the same name, the template is still saved and CIPP warns you. Keep one template per policy.

## Writing a template by hand

A template written by hand is checked before it is saved and refused with the reason when the list below applies. The deploy applies further checks of its own, so a saved template can still be refused when it is deployed.

- it is not valid JSON, or has no `Name` or no `ApplySensitivityLabel.DisplayName`;
- it has a `Mode`, because a template holds none;
- a location is anything other than `["All"]`;
- a rule has no `Name`, has a `Workload` other than `Exchange`, `SharePoint` or `OneDriveForBusiness`, or has an `AdvancedRule` that is not a JSON object with a `Condition`;
- two rules share a name;
- an information type has no `Name`, or a trainable classifier has no `Id`;
- the overwrite setting is not one of the two above, or is "Emails only" with neither an `ExchangeLocation` nor a rule for Exchange. With a rule for Exchange and no location it is saved as a template that can only update an existing policy.

```json
{
  "Name": "Auto-label regulated data as Restricted",
  "Comment": "Simulation first; turn on per tenant after review.",
  "ApplySensitivityLabel": { "DisplayName": "Restricted" },
  "OverwriteLabel": false,
  "ApplySensitivityLabelOverwriteWorkloads": "Exchange, SharePoint, OneDriveForBusiness",
  "SharePointLocation": ["All"],
  "OneDriveLocation": ["All"],
  "Rules": [
    {
      "Name": "Regulated identifiers-SPO",
      "Workload": "SharePoint",
      "AdvancedRule": {
        "Version": "1.0",
        "Condition": {
          "Operator": "And",
          "SubConditions": [
            {
              "ConditionName": "ContentContainsSensitiveInformation",
              "Value": [
                {
                  "Operator": "And",
                  "Groups": [
                    {
                      "Name": "Default",
                      "Operator": "Or",
                      "Sensitivetypes": [
                        { "Name": "U.S. Social Security Number (SSN)", "Mincount": 1, "Maxcount": -1, "Confidencelevel": "Medium" },
                        { "Name": "Credit Card Number", "Mincount": 1, "Maxcount": -1, "Confidencelevel": "High" }
                      ]
                    }
                  ]
                }
              ]
            }
          ]
        }
      }
    }
  ]
}
```

## Table Details

| Column | Description |
| ------ | ----------- |
| Name | The name of the policy the template describes. |
| Label | The label the template applies, with its parent when it is a sublabel. |
| RuleCount | How many rules the template holds. |
| Locations | The locations the template covers, or that it can only update an existing policy. |
| ReplacesExistingLabels | Whether the policy replaces lower-priority labels people chose, in words. |
| GUID | The template's ID in CIPP. |

The Extended Info flyout adds the comment and the rules.

## Table Actions

<table><thead><tr><th>Action</th><th>Description</th><th data-type="checkbox">Bulk Action Available</th></tr></thead><tbody><tr><td>Delete Template</td><td>Deletes the template from CIPP. Auto-labeling policies in tenants are not changed.</td><td>false</td></tr><tr><td>More Info</td><td>Opens the Extended Info flyout with the full details for the selected row.</td><td>false</td></tr></tbody></table>

{% include "../../../../.gitbook/includes/feature-request.md" %}
