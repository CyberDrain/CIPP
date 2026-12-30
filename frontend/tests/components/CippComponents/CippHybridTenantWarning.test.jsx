import React from 'react'
import { describe, it, expect, vi, beforeEach } from 'vitest'
import { screen } from '@testing-library/react'
import TimeAgo from 'javascript-time-ago'
import en from 'javascript-time-ago/locale/en'
import { renderWithProviders } from '../../test-utils'
import { CippHybridTenantWarning } from '../../../src/components/CippComponents/CippHybridTenantWarning'
import { ApiGetCall } from '../../../src/api/ApiCall'

TimeAgo.addLocale(en)

vi.mock('../../../src/api/ApiCall', () => ({
  ApiGetCall: vi.fn(),
}))

const mockOrgResponse = (org) => {
  ApiGetCall.mockReturnValue({
    isSuccess: Boolean(org),
    isFetching: false,
    isError: false,
    data: org ? { Results: [org] } : undefined,
  })
}

describe('CippHybridTenantWarning', () => {
  beforeEach(() => {
    vi.clearAllMocks()
  })

  it('shows the warning alert with last sync time for a hybrid tenant', () => {
    mockOrgResponse({
      onPremisesSyncEnabled: true,
      onPremisesLastSyncDateTime: new Date(
        Date.now() - 15 * 60000
      ).toISOString(),
    })

    renderWithProviders(<CippHybridTenantWarning tenantFilter="contoso.com" />)

    const alert = screen.getByRole('alert')
    expect(alert).toHaveTextContent(/Directory synchronisation/i)
    expect(alert).toHaveTextContent(/Last sync:/i)
  })

  it('shows the warning alert without a last sync clause when timestamp is missing', () => {
    mockOrgResponse({ onPremisesSyncEnabled: true })

    renderWithProviders(<CippHybridTenantWarning tenantFilter="contoso.com" />)

    const alert = screen.getByRole('alert')
    expect(alert).toHaveTextContent(/Directory synchronisation/i)
    expect(alert).not.toHaveTextContent(/Last sync:/i)
  })

  it('renders nothing for cloud-only tenants or when data is missing', () => {
    mockOrgResponse({ onPremisesSyncEnabled: false })
    const { rerender } = renderWithProviders(
      <CippHybridTenantWarning tenantFilter="contoso.com" />
    )
    expect(screen.queryByRole('alert')).not.toBeInTheDocument()

    mockOrgResponse(null)
    rerender(<CippHybridTenantWarning tenantFilter="contoso.com" />)
    expect(screen.queryByRole('alert')).not.toBeInTheDocument()
  })
})
