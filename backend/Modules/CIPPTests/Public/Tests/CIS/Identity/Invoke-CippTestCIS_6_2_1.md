Compromised mailboxes are routinely used to set inbox forwarding rules that exfiltrate every email to attacker infrastructure. Block forwarding at the tenant level.

**Remediation Action**

```powershell
Set-HostedOutboundSpamFilterPolicy -Identity Default -AutoForwardingMode Off
Set-RemoteDomain -Identity Default -AutoForwardEnabled $false
```

Also remove or change any enabled transport rule that redirects mail to an address outside the tenant's accepted domains:

```powershell
Get-TransportRule | Where-Object { $_.RedirectMessageTo } | Format-Table Name, RedirectMessageTo
```

**Links**
- [CIS Microsoft 365 Foundations Benchmark v7.0.0 - 6.2.1](https://www.cisecurity.org/benchmark/microsoft_365)

<!--- Results --->
%TestResult%
