import React from 'react'
import { describe, it, expect, vi, beforeEach } from 'vitest'
import { fireEvent, screen, waitFor } from '@testing-library/react'
import { renderWithProviders, settingsWith } from '../../test-utils'

vi.mock('../../../src/api/ApiCall', async () => (await import('../../mocks/api-call')).apiCallMock())
import { api, getResult, postResult } from '../../mocks/api-call'

vi.mock('../../../src/components/CippComponents/CippFormTenantSelector', () => ({
  CippFormTenantSelector: () => null,
}))

import { CippBackupScheduleDrawer } from '../../../src/components/CippComponents/CippBackupScheduleDrawer'

const tenants = getResult({
  data: [
    { defaultDomainName: 'AllTenants', customerId: 'AllTenants' },
    { defaultDomainName: 'contoso.com', customerId: 'contoso-id' },
  ],
})
const loading = getResult({ isSuccess: false, data: undefined })

// The schedule is stored under TenantFilter, so a domain there is lost when the tenant changes it
describe('CippBackupScheduleDrawer - tenant the schedule is stored under', () => {
  beforeEach(() => {
    api.post = postResult()
  })

  it.each([
    ['the customerId of a tenant', 'contoso.com', 'contoso-id'],
    ['AllTenants for All Tenants', 'AllTenants', 'AllTenants'],
  ])('sends %s', async (_, currentTenant, expected) => {
    api.get = tenants
    renderWithProviders(<CippBackupScheduleDrawer />, { settings: settingsWith({ currentTenant }) })
    fireEvent.click(screen.getByRole('button', { name: 'Add Backup Schedule' }))
    fireEvent.click(await screen.findByRole('button', { name: 'Create Schedule' }))

    await waitFor(() => expect(api.post.mutate).toHaveBeenCalledTimes(1))
    const { data } = api.post.mutate.mock.calls[0][0]
    expect(data.TenantFilter).toBe(expected)
    expect(data.Name).toBe(`CIPP Backup - ${currentTenant}`)
  })

  it('cannot be submitted before the tenant list has loaded', async () => {
    api.get = loading
    renderWithProviders(<CippBackupScheduleDrawer />, {
      settings: settingsWith({ currentTenant: 'contoso.com' }),
    })
    fireEvent.click(screen.getByRole('button', { name: 'Add Backup Schedule' }))
    expect(await screen.findByRole('button', { name: 'Create Schedule' })).toBeDisabled()
  })
})
