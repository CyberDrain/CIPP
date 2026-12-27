import React from 'react'
import { describe, it, expect, vi } from 'vitest'
import { screen } from '@testing-library/react'
import { renderWithProviders, settingsWith } from '../test-utils'

vi.mock('../../src/api/ApiCall', async () =>
  (await import('../mocks/api-call')).apiCallMock()
)
import { api, getResult, paginatedResult, postResult } from '../mocks/api-call'

// the page's wiring is under test; the drawers have their own tests
const drawer = vi.hoisted(() => (label) => (props) => (
  <button
    data-keys={props.relatedQueryKeys.join(',')}
    data-permissions={props.requiredPermissions.join(',')}
    data-gated={props.PermissionButton === PermissionButton}
  >
    {label}
  </button>
))
vi.mock('../../src/components/CippComponents/CippInviteGuestDrawer', () => ({
  CippInviteGuestDrawer: drawer('Invite Guest'),
}))
vi.mock(
  '../../src/components/CippComponents/CippBulkInviteGuestDrawer',
  () => ({ CippBulkInviteGuestDrawer: drawer('Bulk Invite Guests') })
)

import { PermissionButton } from '../../src/utils/permissions'
import Page from '../../src/pages/identity/administration/guest-users/index.jsx'

const rows = paginatedResult([])
const idle = getResult({ isSuccess: false })
api.paginated = () => rows
api.get = () => idle
api.post = postResult()

describe('Guest Users page invite buttons', () => {
  it('offers both invites on a single tenant and refreshes the guest list after one', async () => {
    renderWithProviders(<Page />, {
      settings: settingsWith({ currentTenant: 'contoso.onmicrosoft.com' }),
    })

    for (const name of ['Invite Guest', 'Bulk Invite Guests']) {
      const button = await screen.findByRole('button', { name })
      expect(button.dataset.keys).toBe('ListGuestUsers*')
      expect(button.dataset.permissions).toBe('Identity.User.ReadWrite')
      expect(button.dataset.gated).toBe('true')
    }
  }, 30000)

  it.each(['AllTenants', 'group:1234', null])(
    'hides both invites under %s, where there is no single tenant to invite into',
    async (currentTenant) => {
      renderWithProviders(<Page />, {
        settings: settingsWith({ currentTenant }),
      })

      await screen.findByText('Total Guests')
      expect(screen.queryByRole('button', { name: /Invite Guest/ })).toBeNull()
    },
    30000
  )
})
