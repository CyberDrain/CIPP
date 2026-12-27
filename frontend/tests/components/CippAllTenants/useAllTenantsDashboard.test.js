import {
  deriveCacheSummary,
  deriveIdentitySourceSummary,
} from '../../../src/components/CippAllTenants/useAllTenantsDashboard'

const HOUR = 3600000

const hoursAgo = (hours) => new Date(Date.now() - hours * HOUR).toISOString()

const tenant = (domain, displayName = domain) => ({
  defaultDomainName: domain,
  displayName,
})

const row = (Tenant, Type, hours, Count = 1, Scheduled = true) => ({
  Tenant,
  Type,
  Count,
  LastRefresh: hoursAgo(hours),
  Scheduled,
})

describe('deriveCacheSummary', () => {
  it('ages a tenant by its oldest scheduled collection', () => {
    const summary = deriveCacheSummary(
      [row('a.com', 'Users', 2), row('a.com', 'Mailboxes', 100)],
      [tenant('a.com', 'Alpha')]
    )

    expect(summary.freshness).toEqual({ fresh: 0, stale: 1, missing: 0 })
    expect(summary.staleTenants[0]).toMatchObject({
      name: 'Alpha',
      domain: 'a.com',
      detail: 'Oldest collection 4 days old',
      severity: 'critical',
    })
  })

  it('ignores collections the nightly run never refreshes', () => {
    // On-demand, baseline-only and retired types age forever, so they say nothing about whether
    // this tenant is still syncing.
    const summary = deriveCacheSummary(
      [
        row('a.com', 'Users', 2),
        row('a.com', 'SharePointSharingLinks', 24 * 90, 1, false),
        row('a.com', 'OneDriveQuotas', 24 * 24, 1, false),
        row('a.com', 'SPOTenantSyncClientRestriction', 24 * 22, 1, false),
      ],
      [tenant('a.com', 'Alpha')]
    )

    expect(summary.freshness).toEqual({ fresh: 1, stale: 0, missing: 0 })
    expect(summary.staleTenants).toEqual([])
  })

  it('judges rows without the Scheduled flag, so a cached older response is not all on-demand', () => {
    const summary = deriveCacheSummary(
      [{ Tenant: 'a.com', Type: 'Users', Count: 1, LastRefresh: hoursAgo(2) }],
      [tenant('a.com', 'Alpha')]
    )

    expect(summary.freshness).toEqual({ fresh: 1, stale: 0, missing: 0 })
  })

  it('treats a collection that missed one nightly run as fresh', () => {
    const summary = deriveCacheSummary(
      [row('a.com', 'Users', 40)],
      [tenant('a.com', 'Alpha')]
    )

    expect(summary.freshness).toEqual({ fresh: 1, stale: 0, missing: 0 })
  })

  it('warns between 48 and 72 hours and reports the age in hours', () => {
    const summary = deriveCacheSummary(
      [row('a.com', 'Users', 60)],
      [tenant('a.com', 'Alpha')]
    )

    expect(summary.freshness).toEqual({ fresh: 0, stale: 1, missing: 0 })
    expect(summary.staleTenants[0]).toMatchObject({
      detail: 'Oldest collection 60 hours old',
      severity: 'warning',
    })
  })

  it('attaches only the collections that are behind, oldest first', () => {
    const summary = deriveCacheSummary(
      [
        row('a.com', 'Users', 2),
        row('a.com', 'SPOTenant', 216),
        row('a.com', 'Mailboxes', 72.5),
        row('a.com', 'Groups', 29),
      ],
      [tenant('a.com', 'Alpha')]
    )

    const [alpha] = summary.staleTenants
    expect(alpha.collections.map((entry) => entry.type)).toEqual([
      'SPOTenant',
      'Mailboxes',
    ])
    expect(alpha.collections[0].ageHours).toBeCloseTo(216, 1)
    expect(alpha.collections[0].lastRefresh).toBeTruthy()
  })

  it('sorts never cached first, then oldest, without truncating the list', () => {
    const tenants = ['a', 'b', 'c', 'd', 'e', 'f'].map((letter) =>
      tenant(`${letter}.com`)
    )
    const summary = deriveCacheSummary(
      [
        row('a.com', 'Users', 100),
        row('b.com', 'Users', 400),
        row('c.com', 'Users', 200),
        row('d.com', 'Users', 50),
        row('e.com', 'Users', 300),
      ],
      tenants
    )

    // f.com has no rows at all, so it leads; the rest follow oldest first.
    expect(summary.staleTenants.map((entry) => entry.domain)).toEqual([
      'f.com',
      'b.com',
      'e.com',
      'c.com',
      'a.com',
      'd.com',
    ])
  })

  it('still totals ad-hoc collections into the scale figures', () => {
    // Excluding a type from the age judgement must not remove its records from the estate inventory.
    const summary = deriveCacheSummary(
      [
        row('a.com', 'Users', 2, 40),
        row('b.com', 'Users', 2, 60),
        row('a.com', 'SharePointSharingLinks', 24 * 90, 500, false),
      ],
      [tenant('a.com'), tenant('b.com')]
    )

    expect(summary.scale).toEqual([
      { label: 'Users', value: 100, average: 50 },
      { label: 'Mailboxes', value: 0, average: 0 },
      { label: 'Managed devices', value: 0, average: 0 },
    ])
    expect(summary.hasData).toBe(true)
  })

  it('reports tenants with no rows at all as never cached', () => {
    const summary = deriveCacheSummary(
      [row('a.com', 'Users', 2)],
      [tenant('a.com'), tenant('b.com')]
    )

    expect(summary.freshness).toEqual({ fresh: 1, stale: 0, missing: 1 })
    expect(summary.staleTenants[0]).toMatchObject({
      name: 'b.com',
      detail: 'No cached collections found',
      severity: 'critical',
    })
  })
})

describe('deriveIdentitySourceSummary', () => {
  const organization = (Tenant, enabled, syncHours) => ({
    Tenant,
    onPremisesSyncEnabled: enabled,
    onPremisesLastSyncDateTime: syncHours === undefined ? null : hoursAgo(syncHours),
  })

  it('splits tenants into hybrid, cloud only and no data', () => {
    const summary = deriveIdentitySourceSummary(
      [organization('a.com', true, 1), organization('b.com', null)],
      [],
      [tenant('a.com', 'Alpha'), tenant('b.com', 'Beta'), tenant('c.com', 'Gamma')]
    )

    expect(summary).toMatchObject({ hybrid: 1, cloudOnly: 1, noData: 1, stale: 0 })
    expect(summary.rows.map((r) => [r.TenantName, r.Identities, r.SyncStatus])).toEqual([
      ['Alpha', 'Hybrid', 'Syncing'],
      ['Beta', 'Cloud only', ''],
      ['Gamma', 'No data', ''],
    ])
  })

  it('judges the last sync against when the row was cached, not against now', () => {
    // Synced half an hour before a cache run that is itself 30 hours old: healthy when collected.
    const summary = deriveIdentitySourceSummary(
      [organization('a.com', true, 30.5)],
      [row('a.com', 'Organization', 30), row('a.com', 'Users', 1)],
      [tenant('a.com')]
    )

    expect(summary.stale).toBe(0)
  })

  it('flags a hybrid tenant whose sync stopped more than a day before the cache run', () => {
    const summary = deriveIdentitySourceSummary(
      [organization('a.com', true, 24 * 26), organization('b.com', true)],
      [row('a.com', 'Organization', 2)],
      [tenant('a.com'), tenant('b.com')]
    )

    // A hybrid tenant that has never synced has no elapsed time to judge.
    expect(summary).toMatchObject({ hybrid: 2, stale: 1 })
    expect(summary.rows.map((r) => r.SyncStatus)).toEqual([
      'No sync in over 24 hours',
      'Never synced',
    ])
  })

  it('flags a stalled password sync while directory sync is healthy', () => {
    const summary = deriveIdentitySourceSummary(
      [
        { ...organization('a.com', true, 1), onPremisesLastPasswordSyncDateTime: hoursAgo(72) },
        { ...organization('b.com', true, 1), onPremisesLastPasswordSyncDateTime: hoursAgo(1) },
        // Pass-through and federated tenants have no password sync time at all.
        organization('c.com', true, 1),
      ],
      [],
      [tenant('a.com'), tenant('b.com'), tenant('c.com')]
    )

    expect(summary.stale).toBe(1)
    expect(summary.rows.map((r) => r.SyncStatus)).toEqual([
      'No password sync in over 24 hours',
      'Syncing',
      'Syncing',
    ])
  })

  it('matches cached rows to tenants regardless of domain casing', () => {
    const summary = deriveIdentitySourceSummary(
      [organization('Contoso.com', true, 30.5)],
      [row('CONTOSO.com', 'Organization', 30)],
      [tenant('contoso.com')]
    )

    expect(summary).toMatchObject({ hybrid: 1, noData: 0, stale: 0 })
  })

  it('falls back to now when the tenant has no cache time', () => {
    const summary = deriveIdentitySourceSummary(
      [organization('a.com', true, 30)],
      [],
      [tenant('a.com')]
    )

    expect(summary.stale).toBe(1)
  })

  it('ignores cached rows for tenants outside the current scope', () => {
    const summary = deriveIdentitySourceSummary(
      [organization('a.com', true, 1), organization('gone.com', true, 1)],
      [],
      [tenant('a.com')]
    )

    expect(summary.hybrid).toBe(1)
    expect(summary.rows).toHaveLength(1)
  })
})
