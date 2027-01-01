import { fireEvent, screen } from '@testing-library/react'
import { beforeEach, describe, expect, it, vi } from 'vitest'
import { renderWithProviders } from '../test-utils'
import { api, getResult } from '../mocks/api-call'

const seen = vi.hoisted(() => ({ lists: [], client: null }))

vi.mock('../../src/api/ApiCall', async () =>
  (await import('../mocks/api-call')).apiCallMock()
)
vi.mock('../../src/layouts/index', () => ({ Layout: vi.fn() }))
vi.mock('@tanstack/react-query', async (original) => {
  const actual = await original()
  return {
    ...actual,
    useQueryClient: () => (seen.client = actual.useQueryClient()),
  }
})
const router = vi.hoisted(() => ({ query: { id: 'l1' }, back: vi.fn() }))
vi.mock('next/router', () => ({ useRouter: () => router }))
vi.mock('../../src/components/CippComponents/CippHead', () => ({
  CippHead: () => null,
}))
vi.mock('../../src/components/CippPdf/IocLookupReportButton', () => ({
  IocLookupReportButton: (props) => {
    seen.report = props
    return null
  },
}))
// the shared cards are stubbed: these tests pin what the page hands them
vi.mock('../../src/components/CippCards/CippBannerListCard', () => ({
  CippBannerListCard: (props) => {
    seen.lists.push(props)
    return (
      <ul>
        {props.items.map((item) => (
          <li key={item.id}>
            {item.text} | {item.subtext} | {item.statusText}
          </li>
        ))}
      </ul>
    )
  },
}))

import Page from '../../src/pages/tools/ioc-lookup/results'

const lookup = (types) =>
  getResult({
    data: [
      {
        Id: 'l1',
        Name: 'Vendor advisory',
        TenantsSearched: 2,
        LookedFor: '1 IP address',
        IndicatorDetails: types.map((Type) => ({ Type, Value: `${Type}-1` })),
        SearchStartDate: '2026-12-21T09:00:00Z',
        SearchEndDate: '2026-12-28T09:00:00Z',
        StartedDateTime: '2026-12-28T09:00:00Z',
        RequestedBy: 'tech@msp.com',
      },
    ],
  })
const done = (Tenant, extra = {}) => ({
  Tenant,
  Status: 'Done',
  Level: '',
  Checks: [{ Check: 'SignIns', Status: 'Done', Note: '' }],
  ...extra,
})
const show = (tenants, { types = ['IP'], events = [], lookups } = {}) => {
  const views = {
    Tenants: getResult({ data: tenants }),
    Events: getResult({ data: events }),
  }
  const list = lookups ?? lookup(types)
  api.get = (opts) => (!opts.data.Id ? list : views[opts.data.View ?? 'Events'])
  seen.lists = []
  renderWithProviders(<Page />)
}

beforeEach(() => {
  seen.lists = []
})

describe('IOC Lookup results page', () => {
  it('says nothing was found once, in the list, when no tenant matched', () => {
    show([done('contoso.com'), done('fabrikam.com')])
    expect(screen.queryByRole('alert')).toBeNull()
    expect(seen.lists.at(-2).items[0].text).toBe('Nothing found')
    expect(seen.lists.at(-2).items[0].statusText).toBe('Clear')
    expect(seen.lists.at(-2).isCollapsible).toBe(false)
  })

  it('lists tenants with activity first, each with what happened there', () => {
    const events = [
      { Tenant: 'contoso.com', Operation: 'Signed in' },
      { Tenant: 'fabrikam.com', Operation: 'Sign-in that did not succeed' },
    ]
    show(
      [
        done('fabrikam.com', {
          Level: 'Attempts only',
          Finding: 'Sign-in was tried on 1 account and did not succeed.',
          AccountsTried: 1,
        }),
        done('contoso.com', {
          Level: 'Activity found',
          Finding: '1 account had activity.',
          AccountsReached: 1,
        }),
      ],
      { events }
    )
    const found = seen.lists.at(-2).items
    expect(found.map((item) => item.text)).toEqual([
      'contoso.com',
      'fabrikam.com',
    ])
    expect(found[0].subtext).toBe('1 account had activity.')
    expect(found[0].statusColor).toBe('error.main')
    expect(found[0].table.data).toEqual([events[0]])
    expect(found[0].table.simpleColumns).toContain('Operation')
    const action = found[0].table.actions[0]
    expect(action.label).toBe('Start NHI compromise investigation')
    expect(action.link).toBe(
      '/tenant/administration/nhi/case?servicePrincipalId=[ServicePrincipalId]&tenantFilter=[Tenant]&start=true'
    )
    expect(action.condition({ ServicePrincipalId: 'sp-1' })).toBe(true)
    expect(action.condition({ ServicePrincipalId: '' })).toBe(false)
  })

  it('explains each check that applies to the indicators, and names tenants where one could not be done', () => {
    show(
      [
        done('contoso.com', {
          Checks: [
            { Check: 'SignIns', Status: 'Unavailable', Note: 'No licence.' },
            { Check: 'AuditLog', Status: 'Done', Note: '' },
          ],
        }),
        done('fabrikam.com', {
          Checks: [
            { Check: 'SignIns', Status: 'Done', Note: '' },
            { Check: 'AuditLog', Status: 'Done', Note: '' },
          ],
        }),
      ],
      { types: ['IP', 'AppId'] }
    )
    const checks = seen.lists.at(-1).items
    expect(checks.map((item) => item.id)).toEqual([
      'SignIns',
      'AuditLog',
      'AppInstalled',
      'AppCredentials',
      'AppChanges',
      'AppActivity',
    ])
    expect(checks[0].statusText).toBe('Checked in 1 of 2 tenants')
    expect(checks[0].table.data).toEqual([
      { Tenant: 'contoso.com', Reason: 'No licence.' },
    ])
    expect(checks[1].statusText).toBe('Checked in 2 of 2 tenants')
    expect(checks[1].statusColor).toBe('success.main')
    expect(checks[1].subtext).toBe('The Microsoft 365 audit log.')
    expect(
      screen.getByText(/Looked for 1 IP address in 2 tenants/)
    ).toBeVisible()
  })

  it('says it is still searching instead of giving a verdict', () => {
    show([done('contoso.com'), { Tenant: 'fabrikam.com', Status: 'Running' }])
    expect(screen.getByText('Still searching')).toBeVisible()
    expect(seen.lists.at(-2).items[0].text).toBe('Nothing found so far')
  })

  it('drops what it loaded when the page is left, so coming back loads it fresh', () => {
    api.get = getResult({ data: [] })
    const { unmount } = renderWithProviders(<Page />)
    const queryClient = seen.client
    queryClient.setQueryData(['ListIocLookups-tenants-l1'], [])
    queryClient.setQueryData(['ListUsers'], [])
    unmount()
    expect(
      queryClient.getQueryData(['ListIocLookups-tenants-l1'])
    ).toBeUndefined()
    expect(queryClient.getQueryData(['ListUsers'])).toEqual([])
  })

  it('offers the executive report for this lookup and its tenants', () => {
    const tenants = [done('contoso.com'), done('fabrikam.com')]
    show(tenants)
    expect(seen.report.lookupId).toBe('l1')
    expect(seen.report.tenants).toEqual(tenants)
  })

  it('goes back to the list with the Back button', () => {
    show([done('contoso.com')])
    fireEvent.click(screen.getByRole('button', { name: 'Back' }))
    expect(router.back).toHaveBeenCalled()
  })

  it('says so when the lookup was deleted', () => {
    show([], { lookups: getResult({ data: [] }) })
    expect(screen.getByText('This lookup no longer exists')).toBeVisible()
  })
})
