import { screen, waitFor } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { beforeEach, describe, expect, it, vi } from 'vitest'
import { renderWithProviders, settingsWith } from '../test-utils'
import { api, getResult, postResult } from '../mocks/api-call'
import { CippApiDialog } from '../../src/components/CippComponents/CippApiDialog'

const tableProps = vi.hoisted(() => ({ current: null }))
const permissions = vi.hoisted(() => ({ granted: [] }))

vi.mock('../../src/api/ApiCall', async () =>
  (await import('../mocks/api-call')).apiCallMock()
)
vi.mock('../../src/layouts/index', () => ({ Layout: vi.fn() }))
vi.mock('../../src/hooks/use-permissions', () => ({
  usePermissions: () => ({
    checkPermissions: (required) =>
      required.some((entry) => permissions.granted.includes(entry)),
  }),
}))
vi.mock('../../src/components/CippComponents/CippReportDBControls', () => ({
  useCippReportDB: () => ({ cacheColumns: ['Tenant', 'CacheTimestamp'] }),
}))
vi.mock('../../src/components/CippComponents/CippCodeBlock', () => ({
  CippCodeBlock: ({ code }) => <pre data-testid="query">{code}</pre>,
}))
vi.mock('../../src/components/CippComponents/CippTablePage.jsx', () => ({
  CippTablePage: (props) => {
    tableProps.current = props
    return null
  },
}))

import Page from '../../src/pages/security/defender/detection-rules'

const rule = {
  id: 'cipp-1',
  displayName: 'Mail forwarded outside',
  status: 'enabled',
  queryText: 'EmailEvents\n| where Subject == "x"',
  Tenant: 'contoso.com',
}

const renderPage = (
  currentTenant,
  granted = ['Security.Defender.ReadWrite']
) => {
  permissions.granted = granted
  const { unmount } = renderWithProviders(<Page />, {
    settings: settingsWith({ currentTenant }),
  })
  unmount()
  return tableProps.current
}

const actionNamed = (label, currentTenant, granted) =>
  renderPage(currentTenant, granted).actions.find(
    (action) => action.label === label
  )

const submit = async (action, row, currentTenant) => {
  const user = userEvent.setup()
  renderWithProviders(
    <CippApiDialog
      createDialog={{ open: true, handleClose: vi.fn() }}
      title="Confirmation"
      api={action}
      row={row}
    />,
    { settings: settingsWith({ currentTenant }) }
  )
  await user.click(screen.getByRole('button', { name: 'Confirm' }))
  await waitFor(() => expect(api.post.mutate).toHaveBeenCalledTimes(1))
  return api.post.mutate.mock.calls[0][0]
}

beforeEach(() => {
  api.post = postResult()
  api.get = getResult({ isSuccess: false })
})

describe('Custom detections actions', () => {
  it.each(['Save as template', 'Switch on', 'Switch off', 'Remove'])(
    'hides %s from a read-only technician',
    (label) => {
      const action = actionNamed(label, 'contoso.com', [
        'Security.Defender.Read',
      ])
      for (const status of ['enabled', 'disabled']) {
        expect(action.condition({ ...rule, status })).toBe(false)
      }
    }
  )

  it.each([
    ['enabled', false, true],
    ['disabled', true, false],
    ['autoDisabled', true, true],
  ])('offers for a %s rule: on %s, off %s', (status, on, off) => {
    const row = { ...rule, status }
    expect(actionNamed('Switch on', 'contoso.com').condition(row)).toBe(on)
    expect(actionNamed('Switch off', 'contoso.com').condition(row)).toBe(off)
    expect(actionNamed('Remove', 'contoso.com').condition(row)).toBe(true)
  })

  it.each([
    [
      'Switch on',
      'disabled',
      '/api/ExecDefenderDetectionRule',
      { Status: 'enabled' },
    ],
    [
      'Switch off',
      'enabled',
      '/api/ExecDefenderDetectionRule',
      { Status: 'disabled' },
    ],
    ['Remove', 'enabled', '/api/RemoveDefenderDetectionRule', {}],
  ])(
    'sends %s for the rule in its tenant and names it',
    async (label, status, url, extra) => {
      const action = actionNamed(label, 'contoso.com')
      const call = await submit(action, { ...rule, status }, 'contoso.com')
      expect(
        screen.getByText(
          new RegExp(
            `${label} Mail forwarded outside (in|from) contoso\\.com\\?`
          )
        )
      ).toBeTruthy()
      expect(call).toEqual({
        url,
        bulkRequest: true,
        data: [
          {
            tenantFilter: 'contoso.com',
            Rules: [{ id: 'cipp-1', name: 'Mail forwarded outside' }],
            ...extra,
          },
        ],
      })
      expect(action.relatedQueryKeys).toContain('ListDefenderDetectionRules*')
    }
  )

  it('saves a rule as a template, naming the tenant it is read from', async () => {
    const action = actionNamed('Save as template', 'contoso.com')
    const call = await submit(action, rule, 'contoso.com')
    expect(
      screen.getByText(
        /Save Mail forwarded outside from contoso\.com as a template\?.*left out.*in contoso\.com stays/
      )
    ).toBeTruthy()
    expect(call).toEqual({
      url: '/api/AddDefenderDetectionRuleTemplate',
      bulkRequest: true,
      data: [{ tenantFilter: 'contoso.com', ruleId: 'cipp-1' }],
    })
    expect(action.relatedQueryKeys).toContain(
      'ListDefenderDetectionRuleTemplates*'
    )
  })

  it('saves only selected rules that name their tenant', () => {
    const action = actionNamed('Save as template', 'AllTenants')
    expect(
      action.customDataformatter([
        rule,
        { ...rule, Tenant: 'AllTenants' },
        { ...rule, id: undefined },
      ])
    ).toEqual([{ tenantFilter: 'contoso.com', ruleId: 'cipp-1' }])
  })

  it('says switching on runs the rule and its actions at once', () => {
    const { confirmText } = actionNamed('Switch on', 'contoso.com')
    expect(confirmText).toMatch(/run straight away.*automatic actions/)
  })

  it('says removing keeps the alerts and cannot be undone', () => {
    const { confirmText } = actionNamed('Remove', 'contoso.com')
    expect(confirmText).toContain('keeps the alerts')
    expect(confirmText).toContain('cannot be undone')
  })

  it('sends one request per tenant, drops repeats and splits at 100 rules', () => {
    const action = actionNamed('Switch off', 'AllTenants')
    const rows = [
      ...Array.from({ length: 201 }, (_, index) => ({
        ...rule,
        id: String(index),
      })),
      { ...rule, id: '0' },
      { ...rule, Tenant: 'fabrikam.com' },
    ]
    const batches = action.customDataformatter(rows)
    expect(
      batches.map((batch) => [
        batch.tenantFilter,
        batch.Rules.length,
        batch.Status,
      ])
    ).toEqual([
      ['contoso.com', 100, 'disabled'],
      ['contoso.com', 100, 'disabled'],
      ['contoso.com', 1, 'disabled'],
      ['fabrikam.com', 1, 'disabled'],
    ])
  })

  it('never sends a row without one concrete tenant, or one from another tenant', () => {
    const action = actionNamed('Remove', 'AllTenants')
    const rows = [
      { ...rule, Tenant: undefined },
      { ...rule, Tenant: 'AllTenants' },
      { ...rule, Tenant: 'group:7f1c' },
      { ...rule, id: undefined },
    ]
    for (const row of rows) expect(action.condition(row)).toBe(false)
    expect(action.customDataformatter(rows)).toEqual([])
    const other = actionNamed('Remove', 'other.com')
    expect(other.condition(rule)).toBe(false)
    expect(other.customDataformatter([rule])).toEqual([])
  })
})

describe('Custom detections page', () => {
  it('says where the alerts show and what a silent rule means', () => {
    const { tableFilter } = renderPage('contoso.com')
    renderWithProviders(tableFilter)
    expect(screen.getByRole('alert').textContent).toMatch(
      /Incidents and Alerts pages.*collects the data it looks at/
    )
  })

  it('shows the query in the side panel and keeps it out of the table', () => {
    const { offCanvas, simpleColumns } = renderPage('contoso.com')
    renderWithProviders(offCanvas.children(rule))
    expect(screen.getByTestId('query').textContent).toBe(rule.queryText)
    expect(simpleColumns).not.toContain('queryText')
    expect(simpleColumns.slice(0, 2)).toEqual(['Tenant', 'displayName'])
  })
})
