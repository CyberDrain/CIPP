Files uploaded to SharePoint, OneDrive and Teams should be scanned by Safe Attachments to prevent malware spread within the collaboration platform.

**Remediation Action**

```powershell
Set-AtpPolicyForO365 -EnableATPForSPOTeamsODB $true -EnableSafeDocs $true -AllowSafeDocsOpen $false
```

Safe Documents needs the SAFEDOCS service plan (Microsoft 365 A5, E5, G5 or the Microsoft Defender Suite). Without it, leave out `-EnableSafeDocs` and `-AllowSafeDocsOpen`.

**Links**
- [CIS Microsoft 365 Foundations Benchmark v7.0.0 - 2.1.5](https://www.cisecurity.org/benchmark/microsoft_365)

<!--- Results --->
%TestResult%
