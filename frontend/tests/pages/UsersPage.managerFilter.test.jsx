import React from 'react'
import { describe, it, expect, vi, beforeEach } from 'vitest'
import { screen, waitFor, within } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { renderWithProviders, settingsWith } from '../test-utils'

vi.mock('../../src/api/ApiCall', async () =>
  (await import('../mocks/api-call')).apiCallMock()
)
import { api, getResult, paginatedResult, postResult } from '../mocks/api-call'

// the users table is under test; the page's drawers and actions are not
vi.mock('../../src/components/CippComponents/CippUserActions', () => ({
  useCippUserActions: () => [],
}))
vi.mock('../../src/components/CippComponents/CippAddUserDrawer', () => ({
  CippAddUserDrawer: () => null,
}))
vi.mock('../../src/components/CippComponents/CippBulkUserDrawer', () => ({
  CippBulkUserDrawer: () => null,
}))
vi.mock('../../src/components/CippComponents/CippInviteGuestDrawer', () => ({
  CippInviteGuestDrawer: () => null,
}))
vi.mock(
  '../../src/components/CippComponents/CippBulkInviteGuestDrawer',
  () => ({
    CippBulkInviteGuestDrawer: () => null,
  })
)
vi.mock('../../src/components/CippComponents/CippApiLogsDrawer', () => ({
  CippApiLogsDrawer: () => null,
}))

import Page from '../../src/pages/identity/administration/users/index.jsx'

const rows = paginatedResult([
  {
    id: 'u1',
    displayName: 'Alice Smith',
    userPrincipalName: 'alice@contoso.com',
  },
])
const idle = getResult({ isSuccess: false })
const requests = []
api.paginated = (opts) => {
  requests.push(opts)
  return rows
}
api.get = () => idle
api.post = postResult()

const usersRequests = () =>
  requests.filter((r) => r.url === '/api/ListGraphRequest')
const settings = settingsWith({ currentTenant: 'contoso.onmicrosoft.com' })

describe('Users page managers', () => {
  beforeEach(() => {
    requests.length = 0
  })

  it('loads users without expanding managers, so Graph pages 999 at a time', async () => {
    renderWithProviders(<Page />, { settings })
    await screen.findByText('1-1 of 1')

    const data = usersRequests().at(-1).data
    expect(data.$top).toBe(999)
    expect(Object.keys(data).map((k) => k.toLowerCase())).not.toContain(
      '$expand'
    )
  }, 30000)

  it('adds the manager expand when Include managers is chosen, and drops it when cleared', async () => {
    const user = userEvent.setup()
    renderWithProviders(<Page />, { settings })
    await screen.findByText('1-1 of 1')

    await user.click(screen.getByRole('button', { name: /Filters/ }))
    const menu = await screen.findByRole('menu')
    await user.click(
      within(menu).getByRole('menuitem', { name: 'Include managers' })
    )
    await waitFor(() =>
      expect(usersRequests().at(-1).data.$expand).toBe(
        'manager($select=id,userPrincipalName,displayName)'
      )
    )
    expect(usersRequests().at(-1).data.$top).toBe(999)

    await user.click(screen.getByRole('button', { name: /Filters/ }))
    await user.click(
      within(await screen.findByRole('menu')).getByRole('menuitem', {
        name: 'Include managers',
      })
    )
    await waitFor(() =>
      expect(usersRequests().at(-1).data.$expand).toBeUndefined()
    )
  }, 30000)
})
