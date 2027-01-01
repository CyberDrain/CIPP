# Security Policy

## Supported Versions

The current release is the only supported version. However if you find a security issue in an older release feel free to also report this in case of regression.

It is important to understand past mistakes to help avoid repeating them in the future.

## Reporting a Vulnerability

Reporting a vulnerability is best done by emailing [security@cyberdrain.com](mailto:security@cyberdrain.com). You can also message an administrator directly on the CyberDrain Discord. The administrators involve all relevant contributors in discussing the issue in private and addressing it if appropriate. Your cooperation in reporting security issues in this way assists in making any fix available as soon as possible without endangering other users of the product.

After an issue is resolved the project may publish a summary of it. Instance details are left out, and you are only named if you ask to be.

### What a Report Must Include

* The Azure App Service name of the instance you tested, for example `cipp12345x`.
* The date and time of your testing, with the time zone.
* The version of the CIPP image the instance was running.
* The steps to reproduce the issue, a proof of concept we can run, and what an attacker gains from it.

We decline reports that are based only on reading the code and were not tested on a running instance, and reports that come without this instance data.

## Scope

### In Scope

* The CIPP code in the [CyberDrain/CIPP](https://github.com/CyberDrain/CIPP) repository: the current release and the `dev` branch.
* [Craft](https://github.com/CyberDrain/Craft), the runtime CIPP runs on.
* The official container image, `ghcr.io/cyberdrain/cipp`.

Test on your own CIPP instance, self-hosted in your own Azure environment and set up the way the CIPP documentation recommends.

The reports that matter most to us are:

* getting into a CIPP instance without signing in, or around the sign-in, when the instance runs the configuration recommended in the CIPP documentation;
* reaching a tenant or another customer's data that your account has no access to;
* doing something your CIPP role does not allow;
* running code on the server;
* reading secrets such as tokens, keys or credentials.

### Out of Scope

* CIPP instances hosted by CyberDrain, including your own. Microsoft's policies do not allow testing on them. Self-host CIPP in your own Azure environment to test.
* CIPP instances that belong to someone else.
* Instances that do not run the configuration recommended in the CIPP documentation: local Docker installs, conversions, and instances with other changes to EasyAuth.
* Microsoft 365, Entra ID, Azure, GitHub, Discord and other services we do not run. Report those to the vendor.
* Forks, modified copies, and issues in an older release that are fixed in the current one.
* A self-hosted instance its owner configured insecurely, such as one published without authentication.
* Anything a role is meant to be able to do. A CIPP admin changing settings or managing the tenants they have access to is not a vulnerability.
* Denial of service, load testing, brute forcing and spam.
* Social engineering, phishing or physical attacks on our staff, contributors or customers.
* Attacks that need a device, browser or account that is already compromised.
* Findings without a demonstrated security impact: missing security headers or cookie flags, SPF, DKIM or DMARC settings, TLS cipher choices, version banners, clickjacking on pages without a sensitive action, self-XSS, logout CSRF, missing rate limits, and open redirects that lead nowhere further.
* An outdated dependency without a working exploit against CIPP.
* Output from a scanner or an AI tool that you have not verified yourself.
* Issues that are already reported, already in a published advisory, or already in the public issue tracker.

## Bounties and Rewards

This project is a subscription-funded open-source effort, so it cannot pay for every report.

For a _critical_ exploit, involving things like remote code execution or an API data leak, the project pays a reward of $1,000. CyberDrain decides whether a report is critical, not the reporter. Other valid reports may be rewarded with official CyberDrain swag, such as a t-shirt or hoodie, at the project's discretion.

### Rules for Rewards

* Send the full report first. We do not discuss rewards before we have the details, and we do not answer messages that only ask whether we pay bounties or that say a bug exists without saying what it is.
* A report that lacks anything listed under "What a Report Must Include" does not qualify.
* Rewards cannot be exchanged or negotiated. CyberDrain decides the severity of a report and whether it qualifies.
* Only the first report of an issue qualifies. Out-of-scope findings do not.
* There is one reward per root cause, however many ways it can be exploited or reported.
* A reward is paid after we have confirmed and fixed the issue.
* CyberDrain staff, and contributors reporting code they wrote themselves, cannot claim a reward. Neither can anyone we are not legally allowed to pay.
* We can change or end the rewards at any time.
* We do not pay invoices for research or audits we did not order.
* Asking for payment in return for details, or tying a disclosure deadline to payment, is extortion. We close those reports without a reply and report them to the authorities, and the Safe Harbor in the [Vulnerability Disclosure Policy](../cipp-community-vulnerability-disclosure-policy.md) does not cover them.

## Investigating Vulnerabilities

Please see the Vulnerability Disclosure Policy for more information on how to investigate vulnerabilities and associated commitments and expectations.
