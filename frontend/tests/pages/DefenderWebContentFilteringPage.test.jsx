import { screen, waitFor } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { beforeEach, describe, expect, it, vi } from 'vitest'
import { renderWithProviders, settingsWith } from '../test-utils'
import { api, getResult, postResult } from '../mocks/api-call'
import { CippApiDialog } from '../../src/components/CippComponents/CippApiDialog'

const tableProps = vi.hoisted(() => ({ current: null }))
const permissions = vi.hoisted(() => ({ granted: [] }))
const reportDB = vi.hoisted(() => ({ config: null }))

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
  useCippReportDB: (config) => {
    reportDB.config = config
    return { cacheColumns: [] }
  },
}))
vi.mock('../../src/components/CippComponents/CippTablePage.jsx', () => ({
  CippTablePage: (props) => {
    tableProps.current = props
    return null
  },
}))

import Page from '../../src/pages/security/defender/web-content-filtering'

const policy = {
  policyName: 'Block list',
  blockedCategories: ['Gambling'],
  scope: 'All devices',
  Tenant: 'contoso.com',
}

const removeAction = (
  currentTenant,
  granted = ['Security.Defender.ReadWrite']
) => {
  permissions.granted = granted
  const { unmount } = renderWithProviders(<Page />, {
    settings: settingsWith({ currentTenant }),
  })
  unmount()
  return tableProps.current.actions.find((action) => action.label === 'Remove')
}

beforeEach(() => {
  api.post = postResult()
  api.get = getResult({ isSuccess: false })
})

describe('Defender web content filtering page', () => {
  it('reads the list and can sync the cache for all tenants', () => {
    removeAction('contoso.com')
    expect(reportDB.config).toMatchObject({
      apiUrl: '/api/ListDefenderWebFiltering',
      cacheName: 'DefenderWebFiltering',
      allowAllTenantSync: true,
      serverPagination: true,
      defaultCached: false,
    })
  })

  it('says what else a policy needs and what All Tenants shows', () => {
    removeAction('contoso.com')
    renderWithProviders(tableProps.current.tableFilter)
    const note = screen.getByRole('alert').textContent
    for (const fact of [
      /Web content filtering is on in the Defender portal/,
      /SmartScreen/,
      /network protection is in block mode/,
      /third-party antivirus/,
      /two hours/,
      /tenants whose policies CIPP has collected/,
    ]) {
      expect(note.replace(/\s+/g, ' ')).toMatch(fact)
    }
  })

  it('hides remove from a read-only technician', () => {
    const action = removeAction('contoso.com', ['Security.Defender.Read'])
    expect(action.condition(policy)).toBe(false)
  })

  it.each([['contoso.com'], ['AllTenants'], ['group:7f1c']])(
    'removes the policy by name from the row tenant with %s selected',
    async (selection) => {
      const action = removeAction(selection)
      const row = {
        ...policy,
        Tenant: selection === 'contoso.com' ? 'contoso.com' : 'fabrikam.com',
      }
      expect(action.condition(row)).toBe(true)
      const user = userEvent.setup()
      renderWithProviders(
        <CippApiDialog
          createDialog={{ open: true, handleClose: vi.fn() }}
          title="Confirmation"
          api={action}
          row={row}
        />,
        { settings: settingsWith({ currentTenant: selection }) }
      )
      expect(
        screen.getByText(
          new RegExp(
            `Remove the Defender web content filtering policy Block list from ${row.Tenant}\\?`
          )
        )
      ).toBeTruthy()
      expect(
        screen.getByText(/A baseline that still assigns the CIPP policy/)
      ).toBeTruthy()
      await user.click(screen.getByRole('button', { name: 'Confirm' }))
      await waitFor(() => expect(api.post.mutate).toHaveBeenCalledTimes(1))
      expect(api.post.mutate.mock.calls[0][0]).toMatchObject({
        url: '/api/RemoveDefenderWebFilteringPolicy',
        data: { tenantFilter: row.Tenant, PolicyName: 'Block list' },
      })
      expect(action.relatedQueryKeys).toContain('ListDefenderWebFiltering*')
    }
  )

  it('never offers remove for a row without a concrete tenant', () => {
    const action = removeAction('AllTenants')
    for (const row of [
      { ...policy, Tenant: undefined },
      { ...policy, Tenant: 'AllTenants' },
      { ...policy, policyName: undefined },
    ]) {
      expect(action.condition(row)).toBe(false)
    }
  })
})
