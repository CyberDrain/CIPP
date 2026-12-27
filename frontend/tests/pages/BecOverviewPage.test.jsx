import { screen, within } from '@testing-library/react'
import { beforeEach, describe, expect, it, vi } from 'vitest'
import { renderWithProviders, settingsWith } from '../test-utils'
import { api, getResult } from '../mocks/api-call'

const seen = vi.hoisted(() => ({ map: null }))

vi.mock('../../src/api/ApiCall', async () =>
  (await import('../mocks/api-call')).apiCallMock()
)
vi.mock('../../src/layouts/index', () => ({ Layout: vi.fn() }))
vi.mock('../../src/layouts/TabbedLayout', () => ({ TabbedLayout: vi.fn() }))
vi.mock('../../src/components/CippComponents/CippMap', () => ({
  default: (props) => {
    seen.map = props
    return <div>map</div>
  },
}))

import Page from '../../src/pages/identity/administration/bec'

const day = (n) => `2026-12-${String(n).padStart(2, '0')}T09:00:00Z`
const results = {
  '/api/ListBECReports': getResult({
    data: [1, 2, 3, 4, 5, 6, 7].map((n) => ({
      CaseId: `case-${n}`,
      Tenant: 'contoso.com',
      UserId: `u${n}`,
      UserPrincipalName: `user${n}@contoso.com`,
      Level: n === 6 ? 'High' : 'Low',
      Status: n === 7 ? 'Running' : 'Completed',
      ...(n === 7 ? { RequestedAt: day(27) } : { ExtractedAt: day(n) }),
    })),
  }),
  '/api/ListAccountMonitorDetections': getResult({
    data: [
      {
        Tenant: 'contoso.com',
        UserPrincipalName: 'a@contoso.com',
        UserId: 'ua',
        CaseId: 'case-a',
        Level: 'High',
        LastFlagged: day(3),
        Findings: [{ Label: 'Suspicious inbox rule' }],
      },
      {
        Tenant: 'contoso.com',
        UserPrincipalName: 'b@contoso.com',
        UserId: 'ub',
        Level: 'Low',
        LastFlagged: day(5),
        Findings: [],
      },
      {
        Tenant: 'contoso.com',
        UserPrincipalName: 'gone@contoso.com',
        Level: '',
        LastFlagged: day(9),
      },
    ],
  }),
  '/api/ListAccountMonitorStatus': getResult({
    data: [
      { Type: 'AllTenants', Tenant: 'AllTenants', Health: '1 of 3 healthy' },
      { Type: 'Tenant', Tenant: 'contoso.com', Health: '2 healthy' },
      {
        Type: 'Tenant',
        Tenant: 'fabrikam.com',
        Health: '1/2 healthy',
        ActiveDirectory: 'Healthy',
        Exchange: 'Failed',
        Learning: 'Learning',
      },
      { Type: 'Tenant', Tenant: 'tailspin.com', Health: 'Paused' },
    ],
  }),
  '/api/ListAccountMonitorSignInMap': getResult({
    data: [
      {
        Latitude: 52.4,
        Longitude: 4.9,
        Country: 'NL',
        SignIns: 3,
        Accounts: 2,
        Users: [
          { UserPrincipalName: 'megan@contoso.com', SignIns: 1 },
          {
            UserPrincipalName: 'adele@contoso.com',
            SignIns: 2,
            Addresses: [
              '203.0.113.5',
              '203.0.113.6',
              '2001:db8::1',
              '2001:db8::2',
            ],
          },
        ],
      },
      {
        Latitude: 22.3,
        Longitude: 114.2,
        Country: 'HK',
        SignIns: 4,
        Accounts: 1,
        Users: [
          {
            UserPrincipalName: 'alex@contoso.com',
            SignIns: 4,
            Addresses: ['203.0.113.9'],
          },
        ],
      },
    ],
  }),
}

const renderPage = () =>
  renderWithProviders(<Page />, {
    settings: settingsWith({ currentTenant: 'contoso.com' }),
  })
const row = (name) => screen.getByText(name).closest('a')

beforeEach(() => {
  seen.map = null
  api.get = (opts) => results[opts.url] ?? getResult()
})

describe('Business Email Compromise overview', () => {
  it('lists the five newest cases, newest first, each opening its case', () => {
    renderPage()
    const names = screen
      .getAllByText(/^user\d@contoso\.com$/)
      .map((node) => node.textContent)
    expect(names).toEqual([
      'user7@contoso.com',
      'user6@contoso.com',
      'user5@contoso.com',
      'user4@contoso.com',
      'user3@contoso.com',
    ])
    expect(row('user6@contoso.com')).toHaveAttribute(
      'href',
      '/identity/administration/bec/case?userId=u6&caseId=case-6&tenantFilter=contoso.com'
    )
    expect(within(row('user6@contoso.com')).getByText('High')).toBeVisible()
    expect(screen.getByText('7 cases')).toBeVisible()
    expect(screen.getByText('1 High')).toBeVisible()
    expect(screen.getByText('1 running')).toBeVisible()
  })

  it('puts every known place on the map, naming the accounts that sign in from it', async () => {
    renderPage()
    expect(await screen.findByText('map')).toBeInTheDocument()
    expect(seen.map.markers.map((marker) => marker.position)).toEqual([
      [52.4, 4.9],
      [22.3, 114.2],
    ])
    const popup = (index) =>
      renderWithProviders(<div>{seen.map.markers[index].popup}</div>).container
    const lines = (index) =>
      [...popup(index).querySelectorAll('li')].map((item) =>
        [...item.querySelectorAll('div')]
          .filter((part) => part.children.length === 0)
          .map((part) => part.textContent)
      )
    expect(popup(1).textContent).toContain('4 sign-ins from 1 account (HK)')
    expect(lines(1)).toEqual([
      ['alex@contoso.com', '203.0.113.9', '4 sign-ins'],
    ])
    expect(lines(0)).toEqual([
      [
        'adele@contoso.com',
        '203.0.113.5',
        '203.0.113.6',
        '2001:db8::1',
        '2001:db8::2',
        '2 sign-ins',
      ],
      ['megan@contoso.com', '1 sign-in'],
    ])
    const list = popup(0).querySelector('ul')
    expect(list.style.overflowY).toBe('auto')
    expect(list.style.maxHeight).toBe('240px')
    expect(screen.getByText('2 places')).toBeVisible()
    expect(screen.getByText('2 countries')).toBeVisible()
    expect(screen.getByText('7 sign-ins')).toBeVisible()
  })

  it('still shows the map when no places are known, with a line that says why it is empty', async () => {
    api.get = (opts) =>
      opts.url === '/api/ListAccountMonitorSignInMap'
        ? getResult({ data: [] })
        : (results[opts.url] ?? getResult())
    renderPage()
    expect(await screen.findByText('map')).toBeInTheDocument()
    expect(seen.map.markers).toEqual([])
    expect(screen.getByText(/No sign-in locations are known yet/)).toBeVisible()
  })

  it('lists flagged accounts with what was found, and never starts an investigation from a row', () => {
    renderPage()
    expect(screen.queryByText('gone@contoso.com')).toBeNull()
    expect(screen.getByText('2 flagged')).toBeVisible()
    expect(screen.getByText('1 High or Critical')).toBeVisible()
    expect(
      screen.getByText(/contoso\.com · Suspicious inbox rule · /)
    ).toBeVisible()
    expect(row('a@contoso.com')).toHaveAttribute(
      'href',
      '/identity/administration/bec/case?userId=ua&caseId=case-a&tenantFilter=contoso.com'
    )
    expect(row('b@contoso.com')).toHaveAttribute(
      'href',
      '/identity/administration/bec/flagged-accounts'
    )
  })

  it('names the monitored tenants that need attention, leaving out paused ones', () => {
    renderPage()
    expect(screen.getByText('1 healthy')).toBeVisible()
    expect(screen.getByText('1 need attention')).toBeVisible()
    expect(screen.getByText('1 learning')).toBeVisible()
    expect(
      screen.getByText('Sign-in log: Healthy · Exchange log: Failed')
    ).toBeVisible()
    expect(screen.queryByText('tailspin.com')).toBeNull()
  })

  it('says so in each card that has nothing to list', () => {
    api.get = () => getResult({ data: [] })
    renderPage()
    expect(screen.getByText(/No cases yet/)).toBeVisible()
    expect(screen.getByText('No accounts are flagged.')).toBeVisible()
    expect(screen.getByText(/No tenants are monitored yet/)).toBeVisible()
  })

  it('asks every list for the selected tenant, under a key of its own', () => {
    const calls = []
    api.get = (opts) => {
      calls.push(opts)
      return results[opts.url] ?? getResult()
    }
    renderPage()
    expect(new Set(calls.map((call) => call.url)).size).toBe(4)
    expect(
      calls.every((call) => call.data.tenantFilter === 'contoso.com')
    ).toBe(true)
    expect(calls.every((call) => call.queryKey.endsWith('contoso.com'))).toBe(
      true
    )
    expect(new Set(calls.map((call) => call.queryKey)).size).toBe(4)
  })
})
