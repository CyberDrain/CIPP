import React from 'react'
import { act, screen } from '@testing-library/react'
import TimeAgo from 'javascript-time-ago'
import en from 'javascript-time-ago/locale/en'
try { TimeAgo.addDefaultLocale(en) } catch (e) { /* already added */ }
import { renderWithTheme } from '../../test-utils'
import { TenantInfoCard } from '../../../src/components/CippComponents/TenantInfoCard'

const hoursAgo = (hours) => new Date(Date.now() - hours * 3600000).toISOString()

const organization = (overrides = {}) => ({
  displayName: 'Contoso',
  id: '11111111-1111-1111-1111-111111111111',
  verifiedDomains: [{ name: 'contoso.com', isDefault: true }],
  onPremisesSyncEnabled: null,
  onPremisesLastSyncDateTime: null,
  ...overrides,
})

const renderCard = (data) =>
  renderWithTheme(<TenantInfoCard data={data} isLoading={false} tenantFilter="contoso.com" />)

describe('TenantInfoCard identities', () => {
  it('shows a tenant without directory sync as cloud only', () => {
    renderCard(organization())
    expect(screen.getByText('Cloud only')).toBeInTheDocument()
    expect(screen.queryByText(/Last sync/)).not.toBeInTheDocument()
  })

  it('shows a synced tenant as hybrid with its last sync', () => {
    renderCard(
      organization({ onPremisesSyncEnabled: true, onPremisesLastSyncDateTime: hoursAgo(2) })
    )
    expect(screen.getByText('Hybrid (synced from on-premises)')).toBeInTheDocument()
    expect(screen.getByText(/Last sync/)).toHaveTextContent('2 hours ago')
  })

  it('warns when a hybrid tenant has not synced for over a day', () => {
    const lastSyncColor = (hours) => {
      const { unmount } = renderCard(
        organization({ onPremisesSyncEnabled: true, onPremisesLastSyncDateTime: hoursAgo(hours) })
      )
      const color = getComputedStyle(screen.getByText(/Last sync/)).color
      unmount()
      return color
    }

    expect(lastSyncColor(72)).not.toBe(lastSyncColor(2))
    expect(lastSyncColor(23)).toBe(lastSyncColor(2))
  })

  it('starts warning once an open dashboard crosses the 24 hour mark', () => {
    vi.useFakeTimers()
    try {
      renderCard(
        organization({ onPremisesSyncEnabled: true, onPremisesLastSyncDateTime: hoursAgo(23.5) })
      )
      const color = () => getComputedStyle(screen.getByText(/Last sync/)).color
      const before = color()
      act(() => vi.advanceTimersByTime(3600000))
      expect(color()).not.toBe(before)
    } finally {
      vi.useRealTimers()
    }
  })

  it('shows password sync on its own line and warns on it separately', () => {
    renderCard(
      organization({
        onPremisesSyncEnabled: true,
        onPremisesLastSyncDateTime: hoursAgo(1),
        onPremisesLastPasswordSyncDateTime: hoursAgo(72),
      })
    )
    const directory = screen.getByText(/Last sync/)
    const password = screen.getByText(/Last password sync/)
    expect(password).toHaveTextContent('3 days ago')
    expect(getComputedStyle(password).color).not.toBe(getComputedStyle(directory).color)
  })

  it('leaves password sync out when the tenant does not use it', () => {
    renderCard(
      organization({ onPremisesSyncEnabled: true, onPremisesLastSyncDateTime: hoursAgo(1) })
    )
    expect(screen.queryByText(/Last password sync/)).not.toBeInTheDocument()
  })

  it('reads a hybrid tenant that never synced as never', () => {
    renderCard(organization({ onPremisesSyncEnabled: true }))
    expect(screen.getByText(/Last sync/)).toHaveTextContent('Never')
  })

  it('does not guess when the organization record is missing', () => {
    renderCard(undefined)
    expect(screen.queryByText('Cloud only')).not.toBeInTheDocument()
    expect(screen.queryByText(/Hybrid/)).not.toBeInTheDocument()
  })
})
