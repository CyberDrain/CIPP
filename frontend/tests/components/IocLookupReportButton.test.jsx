import { screen, waitFor } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { renderWithProviders } from '../test-utils'
import { IocLookupReportButton } from '../../src/components/CippPdf/IocLookupReportButton'

let fetchMock

beforeEach(() => {
  fetchMock = vi.fn(() =>
    Promise.resolve({
      ok: true,
      blob: () =>
        Promise.resolve(new Blob(['%PDF-'], { type: 'application/pdf' })),
    })
  )
  vi.stubGlobal('fetch', fetchMock)
  URL.createObjectURL = vi.fn(() => 'blob:ioc-report')
  URL.revokeObjectURL = vi.fn()
})

afterEach(() => {
  vi.unstubAllGlobals()
  vi.restoreAllMocks()
})

const tenants = [
  { Tenant: 'clean.com', Status: 'Done', Level: '' },
  { Tenant: 'running.com', Status: 'Running' },
  { Tenant: 'hit.com', Status: 'Done', Level: 'Activity found' },
]
const requested = () => fetchMock.mock.calls.map(([url]) => String(url))

describe('IocLookupReportButton', () => {
  it('is disabled until a tenant has been searched', () => {
    renderWithProviders(
      <IocLookupReportButton lookupId="l1" tenants={[tenants[1]]} />
    )
    expect(
      screen.getByRole('button', { name: 'Executive Report' })
    ).toBeDisabled()
  })

  it('opens on the first tenant with a finding and renders its report', async () => {
    renderWithProviders(
      <IocLookupReportButton lookupId="l1" tenants={tenants} />
    )
    await userEvent.click(
      screen.getByRole('button', { name: 'Executive Report' })
    )

    await waitFor(() => expect(fetchMock).toHaveBeenCalled())
    expect(requested()[0]).toContain(
      '/api/ExecGetIocLookupReportPdf?Id=l1&tenantFilter=hit.com'
    )
    expect(screen.getByRole('combobox', { name: 'Tenant' }).value).toBe(
      'hit.com (Activity found)'
    )
  })

  it('renders another tenant when one is picked, and leaves out tenants still being searched', async () => {
    renderWithProviders(
      <IocLookupReportButton lookupId="l1" tenants={tenants} />
    )
    await userEvent.click(
      screen.getByRole('button', { name: 'Executive Report' })
    )
    await userEvent.click(screen.getByRole('combobox', { name: 'Tenant' }))
    expect(screen.queryByText(/running\.com/)).toBeNull()
    await userEvent.click(await screen.findByText('clean.com (Nothing found)'))

    await waitFor(() =>
      expect(requested().at(-1)).toContain('tenantFilter=clean.com')
    )
  })
})
