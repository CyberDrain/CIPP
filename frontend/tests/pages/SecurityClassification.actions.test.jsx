import { screen, waitFor } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { beforeEach, describe, expect, it, vi } from 'vitest'
import { renderWithProviders, settingsWith } from '../test-utils'
import { api, getResult, postResult } from '../mocks/api-call'
import { CippApiDialog } from '../../src/components/CippComponents/CippApiDialog'

const tableProps = vi.hoisted(() => ({ current: null }))

vi.mock('../../src/api/ApiCall', async () =>
  (await import('../mocks/api-call')).apiCallMock()
)
vi.mock('../../src/layouts/index', () => ({ Layout: vi.fn() }))
vi.mock('../../src/components/CippComponents/CippTablePage.jsx', () => ({
  CippTablePage: (props) => {
    tableProps.current = props
    return null
  },
}))

import IncidentsPage from '../../src/pages/security/incidents/list-incidents'
import AlertsPage from '../../src/pages/security/incidents/list-alerts'
import DefenderAlertsPage from '../../src/pages/security/incidents/list-mdo-alerts'

const pages = {
  incidents: [IncidentsPage, 'Id', '/api/ExecSetSecurityIncident'],
  alerts: [AlertsPage, 'Id', '/api/ExecSetSecurityAlert'],
  'Defender alerts': [DefenderAlertsPage, 'id', '/api/ExecSetMdoAlert'],
}

const pageActions = (Page) => {
  const { unmount } = renderWithProviders(<Page />, {
    settings: settingsWith({ currentTenant: 'contoso.com' }),
  })
  unmount()
  return Object.fromEntries(
    tableProps.current.actions.map((action) => [action.label, action])
  )
}

const openDialog = (action, row) => {
  expect(action, 'the page offers this action').toBeDefined()
  renderWithProviders(
    <CippApiDialog
      createDialog={{ open: true, handleClose: vi.fn() }}
      title="Confirmation"
      api={action}
      fields={action.fields}
      row={row}
    />,
    { settings: settingsWith({ currentTenant: 'contoso.com' }) }
  )
  return userEvent.setup()
}

const choose = async (user, field, option) => {
  await user.click(screen.getByRole('combobox', { name: field }))
  await user.click(await screen.findByRole('option', { name: option }))
}

const offered = async (user) => {
  await user.click(screen.getByRole('combobox', { name: /^Determination/ }))
  const names = (await screen.findAllByRole('option')).map((o) => o.textContent)
  await user.keyboard('{Escape}')
  return names
}

const confirmButton = () => screen.getByRole('button', { name: 'Confirm' })

// Form validity settles on a later tick; without this a disabled check can pass early
const settle = () => new Promise((resolve) => setTimeout(resolve, 100))

const submit = async (user) => {
  await waitFor(() => expect(confirmButton()).toBeEnabled())
  await user.click(confirmButton())
  await waitFor(() => expect(api.post.mutate).toHaveBeenCalledTimes(1))
  return api.post.mutate.mock.calls[0][0]
}

beforeEach(() => {
  api.post = postResult()
  api.get = getResult({ isSuccess: false })
})

describe('Set classification', () => {
  it.each(Object.entries(pages))(
    'sends both values for the row on the %s page',
    async (_, [Page, idField, url]) => {
      const row = { [idField]: 'item-1', Tenant: 'contoso.com' }
      const user = openDialog(pageActions(Page)['Set classification'], row)
      await choose(user, /^Classification/, 'True positive')
      await choose(user, /^Determination/, 'Phishing')

      const call = await submit(user)

      expect(call.url).toBe(url)
      expect(call.data).toEqual({
        tenantFilter: 'contoso.com',
        GUID: 'item-1',
        Classification: 'truePositive',
        Determination: 'phishing',
      })
    }
  )

  it('cannot be confirmed until both are chosen', async () => {
    const action = pageActions(IncidentsPage)['Set classification']
    const user = openDialog(action, { Id: '1' })
    await settle()
    expect(confirmButton()).toBeDisabled()
    expect(
      screen.queryByRole('combobox', { name: /^Determination/ })
    ).toBeNull()

    await choose(user, /^Classification/, 'False positive')

    await settle()
    expect(confirmButton()).toBeDisabled()
    await choose(user, /^Determination/, 'Not malicious')
    await waitFor(() => expect(confirmButton()).toBeEnabled())
  })

  it('offers only the determinations of the chosen classification', async () => {
    const action = pageActions(IncidentsPage)['Set classification']
    const user = openDialog(action, { Id: '1' })

    await choose(user, /^Classification/, 'True positive')
    expect(await offered(user)).toEqual([
      'Multi-stage attack',
      'Phishing',
      'Malware',
      'Unwanted software',
      'Compromised account',
      'Malicious user activity',
      'Other',
    ])

    await choose(user, /^Classification/, 'Informational, expected activity')
    expect(await offered(user)).toEqual([
      'Security test',
      'Line-of-business application',
      'Confirmed activity',
      'Other',
    ])

    await choose(user, /^Classification/, 'False positive')
    expect(await offered(user)).toEqual([
      'Not malicious',
      'Not enough data to validate',
      'Other',
    ])
  })

  it('drops a determination the new classification does not allow', async () => {
    const action = pageActions(IncidentsPage)['Set classification']
    const user = openDialog(action, { Id: '1' })
    await choose(user, /^Classification/, 'True positive')
    await choose(user, /^Determination/, 'Malware')

    await choose(user, /^Classification/, 'False positive')

    await settle()
    expect(confirmButton()).toBeDisabled()
    expect(screen.getByRole('combobox', { name: /^Determination/ }).value).toBe(
      ''
    )
  })

  it('sends one request per selected row', async () => {
    const action = pageActions(DefenderAlertsPage)['Set classification']
    const user = openDialog(action, [
      { id: 'a1', tenant: 'contoso.com' },
      { id: 'a2', tenant: 'contoso.com' },
    ])
    await choose(user, /^Classification/, 'False positive')
    await choose(user, /^Determination/, 'Other')

    const call = await submit(user)

    expect(call.bulkRequest).toBe(true)
    expect(
      call.data.map((d) => [d.GUID, d.Classification, d.Determination])
    ).toEqual([
      ['a1', 'falsePositive', 'other'],
      ['a2', 'falsePositive', 'other'],
    ])
  })
})

describe('Defender alert statuses', () => {
  it('offers only the statuses a Defender alert has', async () => {
    const actions = pageActions(DefenderAlertsPage)
    expect(actions['Set status to active']).toBeUndefined()

    const user = openDialog(actions['Set status to new'], { id: 'a1' })
    const call = await submit(user)

    expect(call.data.Status).toBe('new')
  })
})

describe('Classification when resolving', () => {
  it.each(Object.entries(pages))(
    'is optional on the %s page',
    async (_, [Page, idField]) => {
      const action = pageActions(Page)['Set status to resolved']
      const user = openDialog(action, { [idField]: 'item-1' })

      const call = await submit(user)

      expect(call.data.Status).toBe('resolved')
      expect(call.data.Classification).toBeFalsy()
      expect(call.data.Determination).toBeFalsy()
    }
  )

  it.each(Object.entries(pages))(
    'goes with the status on the %s page',
    async (_, [Page, idField]) => {
      const action = pageActions(Page)['Set status to resolved']
      const user = openDialog(action, { [idField]: 'item-1' })
      await choose(user, /^Classification/, 'Informational, expected activity')
      await settle()
      expect(confirmButton()).toBeDisabled()
      await choose(user, /^Determination/, 'Security test')

      const call = await submit(user)

      expect(call.data).toMatchObject({
        GUID: 'item-1',
        Status: 'resolved',
        Classification: 'informationalExpectedActivity',
        Determination: 'securityTesting',
      })
    }
  )
})
