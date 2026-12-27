Guest accounts proliferate over time. A recurring access review catches stale guests and revokes access automatically.

The test passes when at least one access review scoped to guest users meets every CIS setting. Access reviews need Microsoft Entra ID Governance or Entra ID P2.

**Remediation Action**

Microsoft Entra > ID Governance > Access reviews > New access review, scoped to guest users only, with:

- Recurrence: monthly or more frequent, end: never
- Duration: 14 days or less
- At least one reviewer
- Auto apply results to resource: on
- If reviewers don't respond: remove access
- Justification required, mail notifications and reminders: on

**Links**
- [CIS Microsoft 365 Foundations Benchmark v7.0.0 - 5.3.2](https://www.cisecurity.org/benchmark/microsoft_365)

<!--- Results --->
%TestResult%
