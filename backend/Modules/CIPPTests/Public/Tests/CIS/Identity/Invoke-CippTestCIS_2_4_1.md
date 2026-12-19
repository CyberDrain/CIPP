Priority Account Protection applies extra scrutiny to high-value mailboxes (executives, finance) and surfaces them in Defender for triage.

**Remediation Action**

1. Turn on **Priority account protection** in Microsoft Defender under **Settings > Email & collaboration**.
2. Tag executives, finance and IT admins as Priority Accounts under **User tags**.
3. Create two alert policies, one for **Detected malware in an email message** and one for **Phishing email detected at time of delivery**: severity High, mail direction Inbound, recipient tag **Priority account**, with an email recipient.

**Links**
- [CIS Microsoft 365 Foundations Benchmark v7.0.0 - 2.4.1](https://www.cisecurity.org/benchmark/microsoft_365)

<!--- Results --->
%TestResult%
