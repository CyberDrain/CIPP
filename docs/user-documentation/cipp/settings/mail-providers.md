---
description: Teach the Domain Analyser about mail providers it does not recognise.
---

# Mail Providers

Opened from the Mail Providers card on the General tab of [Application Settings](README.md), this page lists every mail provider the Domain Analyser can detect, both the ones built into CIPP and any you have added. The detected provider decides the SPF include and DKIM selectors a domain is checked against, and is what the Mail Provider rule in [tenant groups](../../tenant/administration/tenants/groups/edit.md) matches on.

| Column      | Description                                                                                          |
| ----------- | ---------------------------------------------------------------------------------------------------- |
| Name        | The provider name shown in Domain Analyser results.                                                  |
| Source      | **BuiltIn** for providers that ship with CIPP, **Custom** for providers added here.                  |
| MxMatch     | The pattern matched against a domain's MX host names to detect this provider.                        |
| SpfInclude  | The SPF include the analyser expects for domains using this provider.                                |

Select a row to see the rest of its settings, including its DKIM selectors, its setup guide links, and whether a custom provider replaces a built-in one.

Custom providers are checked before built-in ones, and the first provider whose pattern matches any of a domain's MX records is used. Changes apply to stored Domain Analyser results at its next run.

## Test MX host

Opens a box for an MX host name, for example `contoso-com.mail.protection.outlook.com`. Select **Confirm** to see which mail provider that host is detected as and the SPF include the analyser expects for it, or that no provider matches, in which case its domains show as Unknown. You can test several host names without closing the box. Use this to check a custom provider before waiting for the analyser to run.

## Add provider

Opens a side panel to add a custom mail provider, for example a filtering service CIPP does not recognise. The form clears after each save, so you can add several in a row.

| Field                         | Description                                                                                                                                                                                       |
| ----------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Provider name                 | The name shown as the detected provider. Required, and must differ from your other custom providers. Using the name of a built-in provider replaces that provider.                             |
| MX pattern                    | A regular expression matched against each MX host name, for example `mx\.example\.com`. Required. Escape dots with `\.` so they match only a dot.                                               |
| Expected SPF include          | The domain customers add to their SPF record, for example `spf.example.com`. Put `{0}` where the SPF replace values should go.                                                                 |
| SPF match pattern             | Optional. A regular expression for providers whose SPF include is different for every customer. An include matching it counts as correct.                                                      |
| SPF replace values            | Optional. Comma separated names of groups in the MX pattern, such as `Region` for `(?<Region>[a-z]{2})`, that fill `{0}` in the SPF include. `DomainNameDashNotation` fills in the domain with dashes instead of dots. |
| DKIM selectors                | Comma separated DKIM selectors the provider signs with, for example `selector1, selector2`.                                                                                                       |
| Selectors that must pass      | How many of the DKIM selectors must be valid for DKIM to pass. Defaults to 1.                                                                                                                     |
| MX, SPF and DKIM setup guides | Optional links to the provider's own setup instructions, shown beside each result in the Domain Analyser.                                                                                         |

A pattern that is not a valid regular expression, or an SPF replace value that is not a group in the MX pattern, is rejected with an error and nothing is saved.

## Row actions

| Action   | Description                                                                                                                                                     |
| -------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Edit     | Changes a custom provider. Shown on custom providers only.                                                                                                       |
| Override | Opens the provider form filled in from a built-in provider. Saving it with the same name replaces how that built-in provider is detected. Shown on built-in providers only. |
| Delete   | Removes a custom provider. If it replaced a built-in provider, the built-in detection comes back.                                                               |

{% hint style="warning" %}
Mail providers apply to every tenant, so only users whose role reaches every tenant can add, change or delete them.
{% endhint %}

{% include "../../../../.gitbook/includes/feature-request.md" %}
