Privileged role membership should not be permanent. Recurring access reviews force re-justification and remove role drift.

The test passes when each of these roles has an access review that meets every CIS setting: Global Administrator, Privileged Role Administrator, Exchange Administrator, SharePoint Administrator, Teams Administrator and Security Administrator. Access reviews need Microsoft Entra ID Governance or Entra ID P2.

**Remediation Action**

Microsoft Entra > ID Governance > Privileged Identity Management > Microsoft Entra roles > Access reviews > New, for each role above, with:

- Recurrence: monthly or more frequent, end: never
- Duration: 14 days or less
- Scope: all users and groups, all active and eligible assignments
- At least one reviewer, other than the role holder
- Auto apply results to resource: on
- If reviewers don't respond: no change
- Require reason on approval, mail notifications and reminders: on

**Links**
- [CIS Microsoft 365 Foundations Benchmark v7.0.0 - 5.3.3](https://www.cisecurity.org/benchmark/microsoft_365)

<!--- Results --->
%TestResult%
