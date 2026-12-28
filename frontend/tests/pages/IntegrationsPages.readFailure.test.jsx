import React from 'react'
import { describe, it, expect, vi, beforeEach } from 'vitest'
import { screen } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { renderWithProviders } from '../test-utils'

vi.mock('../../src/api/ApiCall', async () =>
  (await import('../mocks/api-call')).apiCallMock()
)
const route = vi.hoisted(() => ({ id: 'Syncro' }))
vi.mock('next/router', () => ({
  useRouter: () => ({
    query: route,
    pathname: '/cipp/integrations/configure',
    push: vi.fn(),
    back: vi.fn(),
  }),
}))
// its table needs real query data, only the page around it matters here
vi.mock(
  '../../src/components/CippIntegrations/CippApiClientManagement',
  () => ({ default: () => <div>API clients</div> })
)
import { ApiGetCall } from '../../src/api/ApiCall'
import { api, getResult } from '../mocks/api-call'

import ConfigurePage from '../../src/pages/cipp/integrations/configure.jsx'
import OverviewPage from '../../src/pages/cipp/integrations/index.jsx'

const idle = getResult({ isSuccess: false })
// a refetch that fails keeps the data of the last good read
const failed = getResult({
  isSuccess: false,
  isError: true,
  data: { Syncro: { Enabled: true } },
  error: {
    response: {
      data: { Results: 'Could not read the integration settings: timeout' },
    },
  },
})

describe('integration settings that cannot be read', () => {
  beforeEach(() => {
    route.id = 'Syncro'
    failed.refetch.mockClear()
    api.get = (opts) =>
      opts?.url === '/api/ListExtensionsConfig' ? failed : idle
  })

  it('shows the error with a retry instead of a form that can be saved', async () => {
    renderWithProviders(<ConfigurePage />)

    expect(
      screen.getByText(/Could not read the integration settings: timeout/)
    ).toBeInTheDocument()
    expect(
      screen.queryByRole('button', { name: 'Submit' })
    ).not.toBeInTheDocument()

    await userEvent.click(screen.getByRole('button', { name: 'Retry' }))
    expect(failed.refetch).toHaveBeenCalledTimes(1)
  })

  it('keeps the CIPP-API page usable, which does not need these settings', () => {
    route.id = 'cippapi'
    renderWithProviders(<ConfigurePage />)

    expect(screen.getByText('API clients')).toBeInTheDocument()
    expect(
      screen.queryByText(/Could not read the integration settings/)
    ).not.toBeInTheDocument()
  })

  it('does not leave the overview cards on Loading', () => {
    renderWithProviders(<OverviewPage />)

    expect(screen.getAllByText('Status unavailable').length).toBeGreaterThan(0)
    expect(screen.queryByText('Loading')).not.toBeInTheDocument()
    // CIPP-API does not depend on the stored settings
    expect(screen.getAllByText('Enabled')).toHaveLength(1)
  })

  it('reads the settings again when the overview is opened after a failed read', () => {
    renderWithProviders(<OverviewPage />)

    const { refetchOnMount } = ApiGetCall.mock.calls.findLast(
      ([opts]) => opts.url === '/api/ListExtensionsConfig'
    )[0]
    expect(refetchOnMount({ state: { status: 'error' } })).toBe('always')
    expect(refetchOnMount({ state: { status: 'success' } })).toBe(false)
  })
})
