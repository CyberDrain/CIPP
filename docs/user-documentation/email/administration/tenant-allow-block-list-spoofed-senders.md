---
description: Allow, block and remove spoofed sender pairs in the tenant allow/block list
hidden: true
noIndex: true
---

# Spoofed Senders

A spoofed sender pair is the address or domain a message shows in **From**, together with the server infrastructure that sends it. When spoof intelligence gets a newsletter service or a scan-to-email copier wrong, a pair tells Exchange Online what to do with it. This page lists the tenant's pairs and lets you add one, change it between allow and block, or remove it. It is the **Spoofed senders** tab of Microsoft's Tenant Allow/Block List.

{% hint style="warning" %}
An allow pair delivers mail that Microsoft judged to be forged. Add it only for a sender you recognise, and keep it narrow: one sender and one sending infrastructure.
{% endhint %}

{% hint style="info" %}
If the **Allow Phishing Simulations in Spoof Intelligence** standard or baseline is set to remove extra entries, it deletes an allow pair added here unless its sending infrastructure is on the standard's list.
{% endhint %}

## Action Buttons

<details>

<summary>Add Spoofed Sender</summary>

Opens the **Add Spoofed Sender** drawer.

| Field                  | Description                                                                                                                                                                                                                  |
| ---------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Select Tenants         | The tenants the pair is added to. More than one can be chosen. Required.                                                                                                                                                     |
| Spoofed sender         | The domain or address shown in **From**: a domain for an outside sender, the full address for your own domains, or `*` for any. Required.                                                                                    |
| Sending infrastructure | The domain from the reverse DNS record of the sending server, its IP address with `/24` when it has none (for example `192.168.100.100/24`), a verified DKIM domain, or `*` for any. Required.                               |
| Spoof type             | **External** when the spoofed domain is not yours, **Internal** when it is one of the tenant's own domains. Required.                                                                                                        |
| Action                 | **Allow** or **Block**. Required.                                                                                                                                                                                            |

`*` can be used for the spoofed sender or for the sending infrastructure, not for both. A pair a tenant already has with the same action is left as it is. A pair it has with the other action is reported as a warning: change its action in the table instead.

</details>

## Table Details

| Column                 | Description                                                  |
| ---------------------- | ------------------------------------------------------------ |
| Spoofed User           | The domain or address shown in **From**.                     |
| Sending Infrastructure | The domain or IP range that sends the messages.              |
| Spoof Type             | `Internal` for the tenant's own domains, otherwise `External`. |
| Action                 | `Allow` or `Block`.                                          |

Pairs never expire. Microsoft allows 1024 pairs per tenant, allow and block together.

A cached list collected before this page existed has no spoofed sender, and its pairs cannot be changed here. Select **Sync** to collect it again.

## Table Actions

<table><thead><tr><th>Action</th><th>Description</th><th data-type="checkbox">Bulk Action Available</th></tr></thead><tbody><tr><td>Set to allow</td><td>Changes a block pair to allow. Offered on block pairs only.</td><td>true</td></tr><tr><td>Set to block</td><td>Changes an allow pair to block. Offered on allow pairs only.</td><td>true</td></tr><tr><td>Remove</td><td>Removes the pair. Spoof intelligence decides about that sender again.</td><td>true</td></tr></tbody></table>

{% include "../../../../.gitbook/includes/feature-request.md" %}
