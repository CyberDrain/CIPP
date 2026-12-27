# Cross-Tenant Access

Cross-tenant access decides how the tenant works with other Microsoft 365 organisations: whether people can be invited in either direction (B2B collaboration), whether Teams shared channels work across the two tenants (B2B direct connect), whether Exchange Free/Busy, MailTips, and calendar sharing work between them (M365 collaboration), and whether the other organisation's MFA and device compliance count towards this tenant's Conditional Access (inbound trust).

This page shows the selected tenant's default settings, which apply to every organisation without its own settings, and each partner organisation that has its own. You can change the default settings, add partner organisations, change them, and remove them. With All Tenants selected you can see across customers which partners are trusted and how.

For a live view of the primary partner tenant, CIPP reads the default policy and partner list with its application identity. The least privileged Microsoft Graph application permission for both reads is `Policy.Read.All`. Customer tenants continue to use delegated access. An empty partner list still shows the default settings.

## Action Buttons

**Add partner organisation** adds an organisation by domain or tenant ID, with its own settings. It uses the same fields as **Edit partner**, described under [Partner settings](#partner-settings), and every setting starts on **Use the default settings**, so anything you leave alone follows the default. The button is not shown with All Tenants selected.

## Table Details

| Column                                          | Description                                                                                                                                              |
| ----------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Organisation                                    | **Default (all other organisations)** for the default settings, otherwise the partner organisation's name.                                               |
| Partner Domain                                  | The partner organisation's default domain.                                                                                                               |
| Tenant ID                                       | The partner organisation's tenant ID.                                                                                                                    |
| B2B Collaboration Inbound / Outbound            | Whether the other organisation's users can be invited into this tenant (inbound), and whether this tenant's users can be invited into theirs (outbound). |
| B2B Direct Connect Inbound / Outbound           | Whether users can join Teams shared channels across the two tenants without a guest account.                                                            |
| M365 Inbound / Outbound                         | Microsoft 365 collaboration trust for users from the other organisation (inbound) and for this tenant's users (outbound).                               |
| Trust MFA / Compliant Devices / Hybrid-Joined Devices | Whether MFA, a compliant device, or a hybrid-joined device from the other organisation satisfies this tenant's Conditional Access.                  |
| Auto Redeem Inbound / Outbound                  | Whether invitations are redeemed automatically, without the consent prompt. Partner organisations only.                                                 |

A setting reads **Allowed** or **Blocked** when it covers all users and all applications, **Uses default** when a partner follows the default settings (with the default's current value in brackets), and **Specific users or apps** when it was set up in Entra for particular users, groups, or applications.

## Table Actions

<table><thead><tr><th>Action</th><th>Description</th><th data-type="checkbox">Bulk Action Available</th></tr></thead><tbody><tr><td>Edit default settings</td><td>Changes the default settings that apply to every organisation without its own settings, including Microsoft 365 sharing and anonymous calendar publishing. Each setting starts on its current value. See <a href="#default-settings">Default settings</a>. Greyed out on partner rows.</td><td>false</td></tr><tr><td>Edit partner</td><td>Changes a partner organisation's settings, including inbound trust and Microsoft 365 sharing. Each setting starts on its current value. See <a href="#partner-settings">Partner settings</a>. Greyed out on the default settings row.</td><td>false</td></tr><tr><td>Remove partner</td><td>Removes the partner organisation's own settings after confirmation, so the default settings apply to it again. Greyed out on the default settings row.</td><td>true</td></tr><tr><td>More Info</td><td>Opens the Extended Info flyout with the full details for the selected row.</td><td>false</td></tr></tbody></table>

The flyout reads the selected row's settings from the tenant as they are now, in two cards: **Cross-tenant settings** and **M365 sharing capabilities**. The second card lists only the sharing capabilities set explicitly on that row. A partner without any of its own may still get sharing from the default settings, so check the default row as well.

{% hint style="info" %}
Microsoft takes up to a minute to show a change, so a partner you just added or removed may not appear in the list straight away.
{% endhint %}

## Default settings

| Field                                                | Description                                                                                                     |
| ---------------------------------------------------- | --------------------------------------------------------------------------------------------------------------- |
| B2B collaboration: their users invited here          | **Allow all**, **Block all**, or **Leave unchanged**.                                                            |
| B2B collaboration: our users invited there           | **Allow all**, **Block all**, or **Leave unchanged**.                                                            |
| B2B direct connect (Teams shared channels): inbound  | **Allow all**, **Block all**, or **Leave unchanged**.                                                            |
| B2B direct connect (Teams shared channels): outbound | **Allow all**, **Block all**, or **Leave unchanged**.                                                            |
| M365 collaboration: inbound                          | **Allow all users**, **Block all users**, or **Leave unchanged**.                                                |
| M365 collaboration: outbound                         | **Allow all users**, **Block all users**, or **Leave unchanged**.                                                |
| Free/Busy, MailTips, Calendar sharing, Anonymous calendar publishing | The sharing levels under **M365 collaboration sharing**. See [Microsoft 365 sharing](#microsoft-365-sharing). |
| Trust MFA from the other organisation                | When on, MFA completed in another organisation satisfies this tenant's Conditional Access.                     |
| Trust compliant devices                              | When on, a device marked compliant by another organisation satisfies this tenant's Conditional Access.         |
| Trust hybrid-joined devices                          | When on, a device hybrid-joined in another organisation satisfies this tenant's Conditional Access.            |

A setting that was set up in Entra for particular users, groups, or applications shows that setup as its current value, and is left alone unless you pick another option.

## Partner settings

| Field                                                | Description                                                                                                                                                               |
| ---------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Partner domain or tenant ID                          | **Add partner organisation** only. Any domain the organisation owns, or its tenant ID. Required.                                                                         |
| B2B collaboration and B2B direct connect settings    | The same four settings as the default, with **Use the default settings** added, which shows the default's current value in brackets.                                      |
| M365 collaboration: inbound / outbound               | **Use the default settings**, **Allow all users**, **Block all users**, or **Leave unchanged**.                                                                            |
| Free/Busy, MailTips, Calendar sharing                | The sharing levels under **M365 collaboration sharing**. Anonymous calendar publishing is set on the default settings only. See [Microsoft 365 sharing](#microsoft-365-sharing). |
| Inbound trust (Conditional Access)                   | **Use the default settings** follows the default's trust. **Set for this organisation** shows the three trust switches so you can choose them for this partner alone.    |
| Automatically redeem invitations: inbound            | When on, this organisation's users invited into the tenant skip the consent prompt.                                                                                      |
| Automatically redeem invitations: outbound           | When on, this tenant's users invited into the other organisation skip the consent prompt.                                                                                |

## Microsoft 365 sharing

Microsoft is rolling out these settings to replace the legacy EWS-based sharing between Microsoft 365 tenants. See the [Microsoft migration guide](https://learn.microsoft.com/en-us/exchange/sharing/migrate-to-m365-xtap).

| Setting                       | Levels                                                       |
| ----------------------------- | ------------------------------------------------------------ |
| Free/Busy                     | Time only, or Time, subject and location.                    |
| MailTips                      | Limited, or All.                                             |
| Calendar sharing              | Time only, Time, subject and location, or Full details.      |
| Anonymous calendar publishing | Time only, Time, subject and location, or Full details. Default settings only. |

Each setting also offers **Leave unchanged**, **Block**, and **Use the default settings** on a partner or **Not configured** on the default settings. Picking a level allows that level for all users and blocks the more detailed ones, so a partner cannot get more detail through the default settings. **Block** blocks every level of that feature, and **Use the default settings** or **Not configured** removes the setting altogether.

These settings control access to this tenant's data by the other organisation. For two-way sharing, configure both tenants. They only take effect when **M365 collaboration: inbound** allows the other organisation, and the dialog warns you when you pick a sharing level while it does not, either directly or through the default settings.

A sharing setting that was set up in Entra for particular users or groups shows **Specific users or groups** and is kept unless you pick another option. Picking another option replaces it for everyone, so change it in Entra instead if those users or groups must stay.

{% hint style="info" %}
To set the same partner organisation on many tenants, for example to trust MFA from your own tenant everywhere, use the **Cross-Tenant Access Partner Organisation** standard in a baseline. Enter `%partnertenantid%` as the partner to use your own tenant. To set the default B2B collaboration, B2B direct connect and tenant restrictions settings on many tenants, use the **Cross-tenant access default settings** standard.
{% endhint %}

{% include "../../../../.gitbook/includes/feature-request.md" %}
