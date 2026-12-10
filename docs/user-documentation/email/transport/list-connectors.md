# Connectors

This page lists the inbound and outbound mail flow connectors configured in the selected tenant's Exchange Online organisation. From here you can create a connector with a form, edit an existing one (including Enhanced Filtering for Connectors), enable, disable, or delete a connector, capture one as a reusable template, and deploy templates out to other tenants. Viewing the list requires the `Exchange.Connector.Read` permission, and every action on the page requires `Exchange.Connector.ReadWrite`.

For a single tenant the list is read live from Exchange Online; the **Live / Cached** switch and the **Sync** button above the table change the source or refresh the cached copy. With **All Tenants** or a tenant group selected, the list always shows the cached data from the last report sync, and **Sync** refreshes it for every tenant in the selection. A running sync shows a queue status button next to **Sync**, where you can follow its progress and cancel it. In those views connectors can be edited, enabled, disabled and deleted, and templates can be deployed, but **New Connector** is unavailable: select a single tenant to create one.

## Action Buttons

<details>

<summary>New Connector</summary>

Opens a form that creates a connector in the selected tenant. Fill in the settings and click **Create Connector**.

The form adapts to the connector:

* **Direction** (new connectors only): **Inbound** for mail coming into Microsoft 365, **Outbound** for mail leaving it. It cannot be changed on an existing connector.
* **Name**, **Comment** and **Enabled**.
* **Where the mail comes from / goes to**: a partner organisation or third-party service, or the customer's own on-premises mail server.
* **Inbound connectors**: sender domains (use `*` for all domains), sender IP addresses, and the domain on the sender's certificate. Partner connectors can also require TLS and only accept the sender domains from the listed IP addresses or certificate. On-premises connectors can treat messages as internal, which is only meant for on-premises servers that are not Exchange. Optionally, limit the connector to some of the tenant's accepted domains, or list other Microsoft 365 organisations to trust as mail sources by their initial domain (for example `contoso.onmicrosoft.com`).
* **Enhanced Filtering (skip listing)** on inbound connectors: use this when mail passes through another filtering service or gateway before Microsoft 365, so Microsoft checks SPF, DKIM and DMARC against the real sender. Choose **Skip the last sending IP** when one gateway sits directly in front of Microsoft 365, or **Skip specific IP addresses** and list the service's IP addresses or ranges. You can limit Enhanced Filtering to a few recipients to try it out first. Turning it **Off** removes the skipped IP addresses and recipients from the connector.
* **Outbound connectors**: recipient domains, whether the connector is only used when a transport rule sends mail to it, delivery by MX record or to your own smart hosts, the TLS level (and the certificate domain when the receiving server's certificate must match a domain), MTA-STS and SMTP DANE validation (both opportunistic by default; turning either off weakens protection against interception, and DANE can be made mandatory), and test mode. On-premises outbound connectors can also route all mail through the on-premises server, apply to all accepted domains, rewrite sender addresses (SRS), and keep hybrid mail flow headers (only turn that on when Microsoft or the Hybrid Configuration Wizard calls for it).

</details>

<details>

<summary>Deploy Template</summary>

Opens a drawer that creates a connector in one or more tenants. Select the target tenants, then pick a saved connector template. The **Preview** tab lists the settings of the connector that will be created; the **JSON** tab shows the same parameters as raw JSON, which you can edit or type in yourself. Click **Deploy Connector** when it looks right. If you are typing the JSON yourself, include a `cippConnectorType` property set to `Inbound` or `Outbound` so CIPP knows which kind of connector to create; templates picked from the list already carry it. The result for each tenant is shown in the drawer, and your tenant selection is kept so you can deploy another.

</details>

## Filters

Preset filters are available from the **Filters** button for **Inbound Connectors** and **Outbound Connectors** rows.

## Table Details

| Column                      | Description                                                                                                                                                                                   |
| --------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Name                        | The connector's name in Exchange Online.                                                                                                                                                      |
| Enabled                     | Whether the connector is currently active. A disabled connector keeps its configuration but carries no mail.                                                                                  |
| Comment                     | The free-text note stored with the connector, often used to record why it exists.                                                                                                             |
| Cippconnectortype           | Whether the connector handles mail arriving at the organisation (`Inbound`) or leaving it (`Outbound`). Both directions are listed together on this page, so this is how you tell them apart. |
| Tls Sender Certificate Name | The certificate name a sending server must present before mail is accepted over an inbound connector.                                                                                         |
| Sender IP Addresses         | The addresses and ranges mail must arrive from for an inbound connector to apply.                                                                                                             |
| Is Transport Rule Scoped    | Whether the connector is used only when a transport rule routes mail to it, rather than for all mail that matches its settings.                                                               |
| Smart Hosts                 | The hosts an outbound connector relays mail through, such as an on-premises server or a filtering service.                                                                                    |
| Tls Settings                | How much encryption is required when mail is handed over, for example `EncryptionOnly` or `DomainValidation`.                                                                                 |
| Tls Domain                  | The domain checked against the receiving server's certificate when domain validation is required.                                                                                             |
| Tenant                      | The tenant the connector belongs to. Shown when All Tenants or a tenant group is selected.                                                                                                    |

Several columns only apply in one direction, so an inbound connector leaves the outbound-only columns empty and the other way round. The full set of properties behind each direction is described in the Microsoft documentation for [Get-InboundConnector](https://learn.microsoft.com/en-us/powershell/module/exchange/get-inboundconnector?view=exchange-ps) and [Get-OutboundConnector](https://learn.microsoft.com/en-us/powershell/module/exchange/get-outboundconnector?view=exchange-ps).

## Table Actions

<table><thead><tr><th>Action</th><th>Description</th><th data-type="checkbox">Bulk Action Available</th></tr></thead><tbody><tr><td>Edit Connector</td><td>Opens the connector form filled in with the selected connector's settings. Change what you need and click <strong>Update Connector</strong>. The form is described under <strong>New Connector</strong> above; the direction cannot be changed.</td><td>false</td></tr><tr><td>Create template based on connector</td><td>Saves the selected connector as a connector template on the <a data-mention href="list-connector-templates.md">list-connector-templates.md</a> page, so its settings can be redeployed to other tenants. Offered one connector at a time, because a bulk selection does not carry each connector's settings through to the template.</td><td>false</td></tr><tr><td>Enable Connector</td><td>Sets the selected connector to <code>Enabled</code> so mail starts flowing through it. Greyed out for a connector that is already enabled, and for a bulk selection unless every selected connector is disabled.</td><td>true</td></tr><tr><td>Disable Connector</td><td>Sets the selected connector to <code>Disabled</code>, which stops mail flowing through it while leaving its configuration in place. Greyed out for a connector that is already disabled, and for a bulk selection unless every selected connector is enabled.</td><td>true</td></tr><tr><td>Delete Connector</td><td>Permanently removes the selected connector from the tenant. Consider using <strong>Create template based on connector</strong> first if you might need to recreate it.</td><td>true</td></tr><tr><td>More Info</td><td>Opens the Extended Info flyout with the full details for the selected row.</td><td>false</td></tr></tbody></table>

{% include "../../../../.gitbook/includes/feature-request.md" %}
