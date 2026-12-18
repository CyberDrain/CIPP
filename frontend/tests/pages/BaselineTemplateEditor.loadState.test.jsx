import React from 'react'
import { describe, it, expect, vi, beforeEach } from 'vitest'
import { screen } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { renderWithProviders } from '../test-utils'
import router from '../mocks/next-router'
import fixture from '../mocks/baseline-tenant-fixture.json'

vi.mock('../../src/api/ApiCall', async () =>
  (await import('../mocks/api-call')).apiCallMock()
)
vi.mock('../../src/components/CippComponents/CippApiDialog', () => ({
  CippApiDialog: () => null,
}))
import { api, getResult } from '../mocks/api-call'

import Page from '../../src/pages/tenant/baselines/template.jsx'

const definitionsResult = getResult({ data: fixture.definitions })
const otherResult = getResult({ data: { Results: [] } })
const route = (baselinesResult) => {
  api.get = (opts) => {
    if (opts?.url === '/api/ListBaselines') return baselinesResult
    if (opts?.url === '/api/ListBaselineStandards') return definitionsResult
    return otherResult
  }
}
const saveButton = () => screen.queryByRole('button', { name: 'Save Baseline' })

describe('Baseline template editor - before the baseline in the address is loaded', () => {
  beforeEach(() => {
    router.query = { id: 'missing-guid' }
    router.pathname = '/tenant/baselines/template'
  })

  it('holds the editor back while the baselines are still loading', () => {
    route(getResult({ isSuccess: false, isPending: true, isFetching: true }))
    renderWithProviders(<Page />)

    expect(screen.getByRole('heading', { name: 'Edit Baseline' })).toBeInTheDocument()
    expect(saveButton()).not.toBeInTheDocument()
    expect(screen.queryByRole('alert')).not.toBeInTheDocument()
  }, 30000)

  it('shows the error and a retry instead of an empty new baseline when the read fails', async () => {
    const failed = getResult({
      isSuccess: false,
      isError: true,
      error: { message: 'Storage is unavailable' },
    })
    route(failed)
    renderWithProviders(<Page />)

    expect(screen.getByRole('alert')).toHaveTextContent('This baseline could not be loaded')
    expect(saveButton()).not.toBeInTheDocument()
    await userEvent.setup().click(screen.getByRole('button', { name: 'Retry' }))
    expect(failed.refetch).toHaveBeenCalled()
  }, 30000)

  it('says the baseline no longer exists when the list does not hold it', () => {
    route(getResult({ data: [fixture.baseline], dataUpdatedAt: Date.now() + 60000 }))
    renderWithProviders(<Page />)

    expect(screen.getByRole('alert')).toHaveTextContent('This baseline no longer exists')
    expect(saveButton()).not.toBeInTheDocument()
  }, 30000)

  it('reads the list again before trusting a miss in a list cached earlier', () => {
    const cached = getResult({ data: [fixture.baseline], dataUpdatedAt: Date.now() - 60000 })
    route(cached)
    renderWithProviders(<Page />)

    expect(cached.refetch).toHaveBeenCalled()
    expect(screen.queryByRole('alert')).not.toBeInTheDocument()
    expect(saveButton()).not.toBeInTheDocument()
  }, 30000)

  it('still opens an empty editor when the address names no baseline', () => {
    router.query = {}
    route(getResult({ isSuccess: false, isPending: true, isFetching: true }))
    renderWithProviders(<Page />)

    expect(screen.getByRole('heading', { name: 'Add Baseline' })).toBeInTheDocument()
    expect(saveButton()).toBeInTheDocument()
  }, 30000)
})
