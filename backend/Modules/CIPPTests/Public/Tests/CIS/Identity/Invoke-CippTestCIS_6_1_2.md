Per-mailbox audit actions (AuditOwner / AuditDelegate / AuditAdmin) determine which mailbox events are written to the audit log. A mailbox whose actions were customised can silently stop recording key forensic events (MailItemsAccessed, SoftDelete, etc.).

A sign-in type that still uses the Microsoft default audit set passes. A customised sign-in type must hold the CIS action list for it. CIS also asks for Copy, FolderBind and MailboxLogin on top of the defaults; this test does not require them on mailboxes that are on the defaults.

**Remediation Action**

Deploy the "Reset mailbox audit actions to the Microsoft defaults" standard, or run:

```powershell
Set-Mailbox -Identity <mailbox> -DefaultAuditSet Admin,Delegate,Owner
```

**Links**
- [CIS Microsoft 365 Foundations Benchmark v7.0.0 - 6.1.2](https://www.cisecurity.org/benchmark/microsoft_365)

<!--- Results --->
%TestResult%
