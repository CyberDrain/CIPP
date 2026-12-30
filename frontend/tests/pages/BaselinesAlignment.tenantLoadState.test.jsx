import React from 'react'
import { describe, it, expect, vi } from 'vitest'
import { screen } from '@testing-library/react'
import { renderWithProviders, settingsWith } from '../test-utils'

vi.mock('../../src/api/ApiCall', async () =>
  (await import('../mocks/api-call')).apiCallMock()
)
vi.mock('../../src/components/CippTable/CippDataTable', () => ({
  CippDataTable: () => null,
}))
import { api, getResult } from '../mocks/api-call'

import Page from '../../src/pages/tenant/baselines/alignment/index.jsx'

const NO_BASELINES = 'No baselines are assigned to this tenant.'
const otherResult = getResult({ data: [] })
const route = (tenantResult) => {
  api.get = (opts) =>
    opts?.url === '/api/ListBaselineAlignment' && opts?.data?.tenantFilter
      ? tenantResult
      : otherResult
}
const renderTenantView = () =>
  renderWithProviders(<Page />, {
    settings: settingsWith({ currentTenant: 'contoso.com' }),
  })

describe('Baseline Alignment tab - tenant view before its data is loaded', () => {
  it('does not claim the tenant has no baselines while the read is running', () => {
    route(
      getResult({ isSuccess: false, isPending: true, fetchStatus: 'fetching', isFetching: true })
    )
    const { container } = renderTenantView()

    expect(screen.queryByText(NO_BASELINES)).not.toBeInTheDocument()
    // Three tiles in the card, plus the score bar's values.
    expect(container.querySelectorAll('.MuiSkeleton-root').length).toBeGreaterThan(3)
    expect(screen.queryByRole('alert')).not.toBeInTheDocument()
  }, 30000)

  it('shows the error instead of "no baselines" when the read fails', () => {
    route(
      getResult({
        isSuccess: false,
        isError: true,
        error: { message: 'Storage is unavailable' },
      })
    )
    renderTenantView()

    expect(screen.getByRole('alert')).toHaveTextContent(
      'The assigned baselines could not be loaded'
    )
    expect(screen.queryByText(NO_BASELINES)).not.toBeInTheDocument()
  }, 30000)

  it('says so once the read returned no assigned baselines', () => {
    route(getResult({ data: { rows: [], stageStates: [], summary: {} } }))
    renderTenantView()

    expect(screen.getByText(NO_BASELINES)).toBeInTheDocument()
  }, 30000)
})
