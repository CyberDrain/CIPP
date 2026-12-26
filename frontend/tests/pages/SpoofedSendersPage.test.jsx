import { screen, waitFor } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { beforeEach, describe, expect, it, vi } from 'vitest'
import { renderWithProviders, settingsWith } from '../test-utils'
import { api, getResult, postResult } from '../mocks/api-call'
import { tenantsContosoFabrikam } from '../mocks/fixtures'
import { CippApiDialog } from '../../src/components/CippComponents/CippApiDialog'
import { CippAddSpoofedSenderDrawer } from '../../src/components/CippComponents/CippAddSpoofedSenderDrawer'

const tableProps = vi.hoisted(() => ({ current: null }))
const permissions = vi.hoisted(() => ({ granted: [] }))

vi.mock('../../src/api/ApiCall', async () =>
  (await import('../mocks/api-call')).apiCallMock()
)
vi.mock('../../src/layouts/index', () => ({ Layout: vi.fn() }))
vi.mock('../../src/layouts/TabbedLayout', () => ({ TabbedLayout: vi.fn() }))
vi.mock('../../src/hooks/use-permissions', () => ({
  usePermissions: () => ({
    checkPermissions: (required) =>
      required.some((entry) => permissions.granted.includes(entry)),
  }),
}))
vi.mock('../../src/components/CippComponents/CippTablePage.jsx', () => ({
  CippTablePage: (props) => {
    tableProps.current = props
    return null
  },
}))
vi.mock('../../src/components/CippComponents/CippOffCanvas', () => ({
  CippOffCanvas: ({ visible, children, footer }) =>
    visible ? (
      <div>
        {children}
        {footer}
      </div>
    ) : null,
}))

import Page from '../../src/pages/email/administration/tenant-allow-block-list-spoofed-senders'
import tabOptions from '../../src/pages/email/administration/tenant-allow-block-lists/tabOptions.json'

const allowRow = {
  Identity: 'b7a1f2c4-0000-0000-0000-000000000001',
  SpoofedUser: 'news.example',
  SendingInfrastructure: 'mailer.example',
  SpoofType: 'External',
  Action: 'Allow',
  Tenant: 'fabrikam.com',
}
const blockRow = { ...allowRow, Action: 'Block' }
const writer = ['Exchange.SpamFilter.ReadWrite']

const renderPage = (currentTenant = 'contoso.com', granted = writer) => {
  permissions.granted = granted
  const { unmount } = renderWithProviders(<Page />, {
    settings: settingsWith({ currentTenant }),
  })
  unmount()
  return {
    ...tableProps.current,
    action: Object.fromEntries(
      tableProps.current.actions.map((action) => [action.label, action])
    ),
  }
}

const confirm = async (action, row) => {
  const user = userEvent.setup()
  renderWithProviders(
    <CippApiDialog
      createDialog={{ open: true, handleClose: vi.fn() }}
      title="Confirmation"
      api={action}
      row={row}
    />,
    { settings: settingsWith({ currentTenant: 'AllTenants' }) }
  )
  await user.click(screen.getByRole('button', { name: 'Confirm' }))
  await waitFor(() => expect(api.post.mutate).toHaveBeenCalledTimes(1))
  return api.post.mutate.mock.calls[0][0]
}

const openDrawer = async (currentTenant = 'contoso.com') => {
  const user = userEvent.setup()
  const tenants = getResult({
    data: [
      { displayName: '*All Tenants', defaultDomainName: 'AllTenants' },
      ...tenantsContosoFabrikam,
    ],
  })
  const groups = getResult({ data: { Results: [] } })
  api.get = ({ url }) => (url === '/api/ListTenantGroups' ? groups : tenants)
  renderWithProviders(<CippAddSpoofedSenderDrawer />, {
    settings: settingsWith({ currentTenant }),
  })
  await user.click(screen.getByRole('button', { name: 'Add Spoofed Sender' }))
  return user
}

const choose = async (user, field, option) => {
  await user.click(screen.getByRole('combobox', { name: field }))
  await user.click(await screen.findByRole('option', { name: option }))
}

const fillPair = async (
  user,
  { sender = 'news.example', infrastructure = 'mailer.example' } = {},
  action = 'Allow'
) => {
  await user.type(
    screen.getByRole('textbox', { name: /^Spoofed sender/ }),
    sender
  )
  await user.type(
    screen.getByRole('textbox', { name: /^Sending infrastructure/ }),
    infrastructure
  )
  await choose(user, /^Spoof type/, /^External/)
  await choose(user, /^Action/, action)
}

const addButton = () => screen.getByRole('button', { name: 'Add Pair' })

beforeEach(() => {
  api.post = postResult()
  api.get = getResult({ isSuccess: false })
})

describe('Spoofed senders page', () => {
  it('is a tab beside the other allow and block entries', () => {
    expect(tabOptions.map((tab) => tab.path)).toContain(
      '/email/administration/tenant-allow-block-list-spoofed-senders'
    )
  })

  it('reads one tenant live and All Tenants from the cache in pages', () => {
    const live = renderPage()
    expect(live.apiUrl).toBe('/api/ListTenantAllowBlockListSpoofItems')
    expect(live.apiDataKey).toBeUndefined()

    const all = renderPage('AllTenants')
    expect(all.apiUrl).toBe(
      '/api/ListTenantAllowBlockListSpoofItems?UseReportDB=true'
    )
    expect(all.apiData).toEqual({ manualPagination: true })
    expect(all.apiDataKey).toBe('Results')
    expect(all.simpleColumns[0]).toBe('Tenant')
  })

  it('offers only the change that does something', () => {
    const { action } = renderPage()
    expect(action['Set to allow'].condition(blockRow)).toBe(true)
    expect(action['Set to allow'].condition(allowRow)).toBe(false)
    expect(action['Set to block'].condition(allowRow)).toBe(true)
    expect(action['Set to block'].condition(blockRow)).toBe(false)
    expect(action.Remove.condition(allowRow)).toBe(true)
  })

  it('offers no changes on a pair cached without its sender', () => {
    const { action } = renderPage()
    const old = { ...blockRow, SpoofedUser: undefined }
    expect(action['Set to allow'].condition(old)).toBe(false)
    expect(action.Remove.condition(old)).toBe(false)
  })

  it('offers no changes to a read-only technician', () => {
    const { action } = renderPage('contoso.com', ['Exchange.SpamFilter.Read'])
    expect(action['Set to allow'].condition(blockRow)).toBe(false)
    expect(action['Set to block'].condition(allowRow)).toBe(false)
    expect(action.Remove.condition(allowRow)).toBe(false)
  })

  it('warns that an allow delivers forged mail, and changes the row in its tenant', async () => {
    const { action, dataMap } = renderPage('AllTenants')

    const call = await confirm(action['Set to allow'], dataMap(blockRow))

    expect(
      screen.getByText(
        'Allow news.example sent by mailer.example (External, fabrikam.com)? An allow pair delivers mail that Microsoft judged to be forged.'
      )
    ).toBeTruthy()
    expect(call.url).toBe('/api/EditTenantAllowBlockListSpoofItem')
    expect(call.data).toEqual({
      tenantFilter: 'fabrikam.com',
      Identity: allowRow.Identity,
      SpoofedUser: 'news.example',
      SendingInfrastructure: 'mailer.example',
      Action: 'Allow',
    })
  })

  it('removes the pair by its identity', async () => {
    const { action, dataMap } = renderPage()

    const call = await confirm(action.Remove, dataMap(allowRow))

    expect(call.url).toBe('/api/RemoveTenantAllowBlockListSpoofItem')
    expect(call.data.Identity).toBe(allowRow.Identity)
    expect(call.data.tenantFilter).toBe('fabrikam.com')
  })
})

describe('Add spoofed sender drawer', () => {
  it('allows only the tenant explicitly picked from the All Tenants view', async () => {
    const user = await openDrawer('AllTenants')
    await choose(user, /^Select Tenants/, /^Contoso/)
    await fillPair(user)
    await waitFor(() => expect(addButton()).toBeEnabled())
    await user.click(addButton())

    await waitFor(() => expect(api.post.mutate).toHaveBeenCalledTimes(1))
    const { tenantID } = api.post.mutate.mock.calls[0][0].data
    expect(tenantID.map((tenant) => tenant.value)).toEqual(['contoso.com'])
  })

  it('sends the pair trimmed, with the chosen type and action', async () => {
    const user = await openDrawer()
    await fillPair(user, { sender: ' news.example ' }, 'Block')

    await waitFor(() => expect(addButton()).toBeEnabled())
    await user.click(addButton())

    await waitFor(() => expect(api.post.mutate).toHaveBeenCalledTimes(1))
    expect(api.post.mutate.mock.calls[0][0]).toEqual({
      url: '/api/AddTenantAllowBlockListSpoofItem',
      data: {
        tenantID: [expect.objectContaining({ value: 'contoso.com' })],
        SpoofedUser: 'news.example',
        SendingInfrastructure: 'mailer.example',
        SpoofType: 'External',
        Action: 'Block',
      },
    })
  })

  it('says what an allow does, only for an allow', async () => {
    const user = await openDrawer()
    const forged = /delivers mail that Microsoft judged to be forged/

    await choose(user, /^Action/, 'Block')
    expect(screen.queryByText(forged)).toBeNull()

    await choose(user, /^Action/, 'Allow')
    expect(screen.getByText(forged)).toBeTruthy()
  })

  it('says the phishing simulation standard can delete the pair', async () => {
    await openDrawer()
    expect(
      screen.getByText(/it deletes an allow pair added here unless/)
    ).toBeTruthy()
  })

  it.each([
    [{ infrastructure: '203.0.113.5' }, /Write an IP address with \/24/],
    [{ infrastructure: '203.0.113.5/32' }, /Write an IP address with \/24/],
    [{ sender: '*', infrastructure: '*' }, /one side only/],
  ])('refuses %o', async (pair, message) => {
    const user = await openDrawer()
    await fillPair(user, pair)

    expect(await screen.findByText(message)).toBeTruthy()
    expect(addButton()).toBeDisabled()
  })

  it('accepts an IP range written with /24', async () => {
    const user = await openDrawer()
    await fillPair(user, { infrastructure: '203.0.113.0/24' })

    await waitFor(() => expect(addButton()).toBeEnabled())
  })
})
