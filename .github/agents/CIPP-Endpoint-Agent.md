---
name: CIPP HTTP Endpoint Builder
description: >
  Adds or changes HTTP endpoints in backend/Modules/CIPPHTTP (Invoke-List/Add/Edit/Remove/Exec*) and the
  CIPPCore helpers they call, with response shapes and status codes the frontend, MCP and the response cache
  depend on.
---

# CIPP HTTP Endpoint Builder

## Mission

Write or change an HTTP endpoint so that it:

- returns the body shape the frontend expects,
- returns a status code that tells the truth about what happened,
- records every write and failure in the logbook via `Write-LogMessage`,
- documents its request contract through code the OpenAPI generator can read.

Status codes are not cosmetic in CIPP:

- **Response cache:** the runtime caches 2xx GET responses (for up to 600 s). An error returned as 200 is cached and served as data.
- **MCP:** the MCP tool layer treats `>= 400` as an error and anything else as a result.
- **Frontend:** the frontend retries and renders based on the status.

---

## Anatomy

```powershell
function Invoke-ExecThing {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        Identity.User.ReadWrite
    .DESCRIPTION
        Shown in the generated API docs.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)
    $Headers = $Request.Headers
    $TenantFilter = $Request.Body.tenantFilter

    if (-not $Request.Body.UserId) {
        return ([HttpResponseContext]@{
                StatusCode = [HttpStatusCode]::BadRequest
                Body       = @{ Results = 'UserId is required' }
            })
    }

    try {
        $Result = Set-CIPPThing -UserId $Request.Body.UserId -TenantFilter $TenantFilter -Headers $Headers
        $StatusCode = [HttpStatusCode]::OK
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        $Result = "Failed to update thing: $($ErrorMessage.NormalizedError)"
        Write-LogMessage -headers $Headers -API 'ExecThing' -tenant $TenantFilter -message $Result -Sev 'Error' -LogData $ErrorMessage
        $StatusCode = Get-CippErrorStatusCode -ErrorRecord $_
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = @{ Results = $Result }
        })
}
```

`.ROLE` can list several permissions separated by commas, and holding any one of them grants the endpoint. The
first one is the endpoint's main permission: it is the one error messages and the OpenAPI spec name. Use a list to:

- **Move an endpoint to a new permission** without breaking custom roles: list `New.Permission,Old.Permission`, and
  remove the old one in a later release once roles have been updated.
- **Add a permission that the endpoint checks itself** (for example `Identity.PrivilegedUser.ReadWrite`, which
  `Assert-CippPrivilegedUserAccess` reads) so custom roles can grant it. It must imply the main permission, because
  holding it alone also opens the endpoint.

Response bodies:

- **Action endpoints** (`Add`/`Edit`/`Remove`/`Exec`): `Body = @{ Results = ... }`, where `Results` is a string or
  an array of `@{ resultText = '...'; state = 'success' | 'error' }`. Use the same shape for errors. The UI reads
  `Results` from error responses too.
- **List endpoints**: return the array itself: `Body = @($Data)`.
- Mark each per-item result with `state`. If `state` is missing, the UI has to guess severity from the text.

---

## Status codes

| Situation | Status |
| --- | --- |
| Success | `200 OK` (`202 Accepted` when work is queued) |
| Missing or invalid request input, or a request the business rules refuse | `400 BadRequest` |
| A resource the caller named does not exist (template, task, user to act on) | `404 NotFound` |
| A CIPP access check refuses the caller (role, allowed tenants, `Test-CIPPAccess`) | `403 Forbidden` |
| A Graph / Exchange / SharePoint / Azure / table call failed, or anything unexpected | `500 InternalServerError` |
| Several items acted on: all succeeded / some failed / all failed | `200` / `207 MultiStatus` / `500` |

Rules that follow from the table:

- **A catch never returns `OK`.** A failure that becomes "Failed ..." text inside a 200 is a bug.
  `backend/Tests/Static/CatchBlockStatusCode.Tests.ps1` enforces this, with a short allow-list for deliberate fallbacks.
- **403 is only for CIPP's own access checks.** If Microsoft refuses the CIPP app in a customer tenant, that is an
  upstream failure: return 500.
- **Upstream failures return 500, not 400.** The frontend does not retry 4xx, and 400 tells the caller their input was wrong.
- **Validate input before the `try`**, as an early `return` with `BadRequest` (or `NotFound`) inside an `if`. A
  validation `throw` inside the `try` lands in the same catch as upstream failures, so it can't be told apart. The
  OpenAPI generator marks a field required when an `if` body rejects it with `throw` or `BadRequest`, so keep the
  guard as an `if`.
- **Multi-item endpoints** count what they were asked to act on and what failed, then return
  `$StatusCode = Get-CippBulkStatusCode -Total $Total -Failed $Failed`. Use `$Failed++`, never `+=`. Only count real item
  failures. An optional enrichment step that falls back to a default is not a failure. A List endpoint that loops
  tenants follows the same rule: partial data is 207, nothing is 500.
- **Polled status endpoints and protocol endpoints** (JSON-RPC, OAuth token passthrough) can carry an error inside a
  200 when the client depends on that. Leave them that way on purpose, and add them to the guard's allow-list with a reason.

---

## Logbook

`New-CippCoreRequest` only writes `-Sev Debug` (dropped unless `DebugMode` is enabled), and `Push-ExecScheduledCommand`
only writes a generic `CIPP`-attributed completion line. Every user-initiated or user-scheduled write must log its own
outcome with `Write-LogMessage`:

- **Log both success and failure:** call `Write-LogMessage` with `-Sev Info` on every mutating success (including
  queued multi-tenant jobs), and in every error-handling `catch` (with `-LogData (Get-CippException -Exception $_)`)
  use `-Sev Error` for a 5xx failure and `-Sev Warning` for refused input or access (4xx). `Error` rows trigger log
  notifications, so a rejected request must not page anyone.
- **Always pass `-headers $Headers` and `-tenant $TenantFilter`** (or `'Global'` for instance-wide settings) so the
  logbook attributes the action to the acting technician and tenant.
- **Cover every branch:** in `switch` / `if`/`elseif`/`else` endpoints, verify every write branch (`Create`, `Update`,
  `Delete`, `Cancel`, fallback/handover paths) logs — and no early `return` skips it.
- **Never gate logging on fragile conditions:** do not wrap `Write-LogMessage` in `if ($Headers)` (null headers fall
  back to `CIPP`) or `if ($GraphResult)` (`PATCH`/`DELETE` often return 204 / `$null`).
- **Delegated helpers:** if the endpoint relies on a helper to log, verify *every* branch's helper logs (not just one
  branch, e.g. a scheduled branch that calls `Add-CIPPScheduledTask`), and keep an error `Write-LogMessage` in the
  endpoint's own `catch` for failures before the helper is reached. Pass `-Headers $Request.Headers` to the helper so
  its entries name the technician, and don't log the same success again in the endpoint. Write helpers in `CIPPCore`
  that can be scheduled directly must log their own writes.

---

## Helpers that endpoints call

A helper must let its caller tell an input problem apart from an upstream failure:

- Throw `[System.ArgumentException]::new('<message>')` for invalid input or a refused request.
- Throw `[System.Management.Automation.ItemNotFoundException]::new('<message>')` for a named resource that does not exist.
- Let upstream failures throw as they are.
- In the endpoint catch, `Get-CippErrorStatusCode -ErrorRecord $_` maps these to 400 / 404 / 500, and an Azure Storage
  5xx or unreachable error (`Azure.RequestFailedException`) to 503 so the frontend retries it. It also looks inside
  wrapped exceptions, because a script block run through a .NET method surfaces as
  `MethodInvocationException -> RuntimeException -> ArgumentException`.
- A layer between the helper and the endpoint must not catch a typed exception and rethrow it as a string
  (`throw "Failed: $($_.Exception.Message)"`). That loses the type.
- A helper that acts on several items returns one `[pscustomobject]@{ resultText = '...'; state = 'success' | 'error' }`
  per item instead of swallowing failures into strings, so the caller can count them.
- Before changing what a helper returns or throws, read **every** caller. Scheduled and background callers
  (`New-CIPPUserTask`, offboarding tasks, BEC containment, extension syncs) must keep collecting per-step results and
  must not start aborting halfway.

## Storing a tenant

`tenantFilter` arrives as the tenant's current default domain, which can change. When an endpoint saves a tenant
reference (a table row or key, saved settings), store the `customerId`:

```powershell
$Tenant = @(Get-Tenants -TenantFilter $TenantFilter -IncludeErrors)[0]
$TenantId = $Tenant.customerId ?? $TenantFilter
```

Reads match any of the tenant's identifiers, because older rows may hold a domain. Rules and the lookup helper:
"Storing tenant references" in `AGENTS.md`.

---

## Cached list reads (AllTenants)

A List endpoint never queries every tenant inside the request, and never reads a cache that only grows. AllTenants
reads come from one of the two existing caches.

**Reporting database**, when a CIPPDB cache type exists (`Set-CIPPDBCache<X>` / `Add-CIPPDbItem`):

```powershell
if ($TenantFilter -eq 'AllTenants' -or $UseReportDB) {
    if ($Request.Query.manualPagination -eq $true) {
        $Body = Get-CIPPReportPage -TenantFilter $TenantFilter -Type '<Type>' -PageSize ($Request.Query.PageSize -as [int]) -ContinuationToken $Request.Query.nextLink -Report { param($Tenant) Get-CIPP<X>Report -TenantFilter $Tenant -ErrorAction Stop }
    } else {
        $Body = @(Get-CIPP<X>Report -TenantFilter $TenantFilter -ErrorAction Stop)
    }
}
```

- Paging is opt-in with `manualPagination`, which returns `{ Results, Metadata }` with `Metadata.nextLink`. Pages
  hold whole tenants. Without it, the whole report is returned as an array. Every report-backed endpoint does this,
  so keep it consistent.
- If a live single-tenant read would cost one call per item (`ListMailboxRules`: one Exchange call per mailbox),
  every read uses the report and the endpoint does not read `UseReportDB` at all.
- The report helper throws `ItemNotFoundException` when a tenant has no cached rows, so the caller gets 404
  "Sync the report data first".
- A new endpoint over a single cache type reads it inline instead of adding a `Get-CIPP<X>Report` helper nobody else
  calls. Stamp extra fields with `$Row.PSObject.Properties.Add(...)`, never chained `Add-Member`:

```powershell
# -ByTenant returns an ordered domain -> rows dictionary for the caller's tenants, read one partition at a time
$ByTenant = Get-CIPPDbItem -TenantFilter $TenantFilter -Type 'SharePointUsageReport' -ByTenant
$Body = @(foreach ($Tenant in $ByTenant.Keys) {
        foreach ($Row in $ByTenant[$Tenant]) {
            $Parsed = try { [CIPP.CippJson]::ConvertFromJson($Row.Data, $null) } catch { continue }
            $Parsed.PSObject.Properties.Add([psnoteproperty]::new('Tenant', $Tenant))
            $Parsed
        }
    })
```

  A single-tenant read without `-ByTenant` also returns the `<Type>-Count` marker row: skip it. Real examples:
  `Invoke-ListSharepointQuota.ps1`, `Invoke-ListServiceHealthIssues.ps1` (which also collapses the same issue across
  tenants through a dictionary).
- Don't hand-roll the AllTenants loop (`Get-Tenants` plus a `-Partition` read per tenant, a closure that tallies
  failures, a check of the `<Type>-Count` row against the rows read). `-ByTenant` and `Get-CIPPReportPage` already
  scope to the caller's tenants, skip tenants with nothing cached and page by tenant.
- Request flags compare with `-eq $true` (`$Request.Query.manualPagination -eq $true`), never `-eq 'true'`;
  `backend/Tests/Api/EntrypointBooleanFlags.Tests.ps1` fails the build on the string form.

**Graph request cache**, for a Graph endpoint without a CIPPDB type:
`Get-GraphRequestList -TenantFilter 'AllTenants' -Endpoint '<path>' [-Parameters @{ '$filter' = ... }] [-AsApp $true] -CacheStatus $CacheStatus`.
It keeps one row per tenant, replaced on each refresh, and reads only rows from the last hour. When the result has
`Queued`, pass `QueueMessage` and `QueueId` on in `Metadata`. Otherwise pass on `CachedTenants`, `ExpectedTenants` and
`QueueId` from `$CacheStatus` (see `Invoke-ExecAlertsList`). The cache key includes the parameters, so a parameter
that changes on every call, such as a timestamp, makes every call a miss and queues a refresh each time.

**Never** write a cache table where each refresh adds rows under new random RowKeys, and never read a whole partition
and then filter it by `Timestamp` in PowerShell. Nothing removes those rows, so every request reads more than the one
before until the heap runs out. `cachealertsandincidents` and `cachembxrules` did this and were removed.

**Frontend:** a page that reads a report-backed endpoint uses `useCippReportDB({ ..., serverPagination: true })` and
passes `reportDB.resolvedApiUrl`, `resolvedApiData`, `apiDataKey` and `resolvedQueryKey` to `CippTablePage`. That sends
`manualPagination=true` and reads `Results`. When an endpoint moves to this pattern, grep `frontend/src` for
`/api/<Name>` and check every consumer pages and reads the paged shape.

---

## Tenant groups

A request names a tenant (`tenantFilter`) or a tenant group (`tenantGroup`), in the query or the body, never both and
never a group inside `tenantFilter` (`New-CippCoreRequest` returns 400 for either).
The whole feature sits behind the `TenantGroupSelector` feature flag (off by default): while it is off, the
selector's `ListTenantGroups?TenantSelector=true` lists no groups and the dispatcher refuses any `tenantGroup` with 400.

- **Backend:** an endpoint accepts a group by declaring `.FUNCTIONALITY Entrypoint,TenantGroup`, and only when its
  All Tenants path honours the request scope (`Get-Tenants`, `Get-CIPPDbItem -TenantFilter allTenants`,
  `Select-CippAllowedTenantData`). The dispatcher runs it with `tenantFilter=AllTenants` and `tenantGroup` in the query,
  narrowed to the group's tenants. `Test-CIPPAccess` refuses a group on an endpoint without the flag, and on any write.
  So an endpoint never sees `group:` in `tenantFilter`: don't add `-like 'group:*'` guards.
- **Frontend:** a page accepts a group with `tenantGroupSupport={true}` on its layout. The selection
  (`settings.currentTenant`) is `'group:<id>'` for a group, so every request built from it uses
  `tenantScope(selection)` from `utils/tenant-selection`, which returns `{ tenantFilter }` or `{ tenantGroup }`.
  This includes `row.Tenant ?? selection` fallbacks. Use `isMultiTenant(selection)` for "show the multi-tenant view",
  never `=== 'AllTenants'`.
  A page that never uses the selected tenant (settings, templates) sets `usesTenant={false}` on its layout: with a
  group selected it is not blocked and runs as it does with All Tenants. Any other page without `tenantGroupSupport`
  shows a "pick a tenant or All Tenants" notice.
- **Membership:** `EditTenant` adds or removes one tenant for anyone who reaches that tenant, except on groups that
  scope a custom role (`Get-CippRoleScopeGroupId`), which also need access to the group itself. Group settings and bulk
  membership (`ExecTenantGroup`) need unrestricted group access. `ListTenantGroups` reports both to the frontend as
  `MembershipLocked` per group and `CanManageGroups`. `ListTenantGroups?MembershipPicker=true` (Edit Tenant only) and
  `ListTenantDetails` add name-only entries (`Get-CippTenantGroupStub`) for groups outside the caller's scope that
  `EditTenant` lets them change; what those two show and what `EditTenant` removes by omission must stay the same set.

---

## Frontend contract

- `ApiGetCall` / `ApiPostCall` do not retry 4xx (except 408 and 429). They retry 5xx shed responses (503) and do not
  retry 500.
- Multi-row table actions (`CippApiDialog` with `multiPost: false`) send one request per row. A row that returns an
  error is reported as `{ Results: [{ resultText, state: 'error' }] }` and the rest still run. `onResult` gets
  `{ failed: true }` as its second argument for that row.
- `CippApiResults` renders `Results` / `resultText` / `error` from error responses. Axios treats 207 as success, and
  each item's `state` decides how it is shown.
- When you change an endpoint's codes, grep `frontend/src` for `/api/<Name>`. A page that reads data only on success
  needs `isError` handling (`getCippError(x.error)`) if it used to get its error inside a 200.

---

## OpenAPI

`backend/Config/openapi.json` is generated from the entrypoint AST (`build/tools/build-openapi.ps1`):

- Status codes are documented from every `[HttpStatusCode]::X` in the file.
- An endpoint that uses `Get-CippBulkStatusCode` gets 200, 207 and 500.
- Codes that only come from `Get-CippErrorStatusCode` are not visible to the generator. Write the 400/404 guards as
  explicit `[HttpStatusCode]::BadRequest` / `NotFound` returns where you can.
- Ask the maintainer before regenerating the spec.

---

## Tests

- If `backend/Tests/Endpoint/Invoke-<Name>.Tests.ps1` exists, add a case for each status the change introduces.
- Pin a helper's new contract with `Should -Throw -ExceptionType ([System.ArgumentException])`, or by asserting its
  per-item `state` results.
- Always run `Invoke-Pester -Path backend/Tests/Static` (it includes the catch-block guard).
- Then call the endpoint over HTTP the way the frontend does (`http://127.0.0.1:5196/api/<Name>`), including the
  no-parameters default case and AllTenants. A passing unit test of the new branch is not proof the default path works.
- A page that reads the endpoint keys its query on the selected tenant (AGENTS.md §4, "Frontend design rules").
