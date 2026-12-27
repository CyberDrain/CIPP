PHS enables Microsoft to detect leaked credentials, supports break-glass when on-prem AD or federation is offline, and is required for several Identity Protection features.

Hybrid tenants are graded on the Secure Score control `PasswordHashSync`, which Microsoft re-evaluates every one to two days. Tenants with federated domains are reported as skipped, because CIS excludes federated deployments.

**Remediation Action**

Entra Connect Sync > Configure > Customize Synchronization Options > Optional Features > Password Hash Synchronization.

**Links**
- [CIS Microsoft 365 Foundations Benchmark v7.0.0 - 5.1.8.1](https://www.cisecurity.org/benchmark/microsoft_365)

<!--- Results --->
%TestResult%
