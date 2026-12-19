import React from 'react'
import { screen, waitFor } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { renderWithProviders } from '../../test-utils'
import {
  CippJobProgress,
  OFFBOARDING_PROGRESS_ACTIONS,
  ONBOARDING_PROGRESS_ACTIONS,
} from '../../../src/components/CippComponents/CippJobProgress'

// a read-only technician: may see the row, may not re-run it
vi.mock('../../../src/hooks/use-permissions', () => ({
  usePermissions: () => ({ checkPermissions: () => false }),
}))
vi.mock('../../../src/components/CippComponents/CippCopyToClipboard', () => ({
  CippCopyToClipBoard: () => null,
}))
vi.mock('../../../src/components/CippComponents/CippApiDialog', () => ({
  CippApiDialog: () => null,
}))

// row shape of ConvertTo-CIPPAsyncDeploymentRow
const row = (overrides = {}) => ({
  Name: 'megan@contoso.com',
  Source: 'Offboarding',
  Status: 'failed',
  TaskId: 'task-1',
  TenantFilter: 'contoso.com',
  Steps: [{ Title: 'Disable sign in', Status: 'failed', Message: 'AD Sync' }],
  ...overrides,
})

let fetchMock
const respond = (status) =>
  fetchMock.mockResolvedValue({
    ok: status === 200,
    status,
    blob: () => Promise.resolve(new Blob(['%PDF-'])),
  })
const renderRows = (rows, actions) =>
  renderWithProviders(<CippJobProgress rows={rows} actions={actions} />)

beforeEach(() => {
  fetchMock = vi.fn()
  vi.stubGlobal('fetch', fetchMock)
  URL.createObjectURL = vi.fn(() => 'blob:report')
  URL.revokeObjectURL = vi.fn()
})

afterEach(() => {
  vi.unstubAllGlobals()
})

describe('CippJobProgress offboarding report', () => {
  it('requests the report for the row task and tenant, without the re-run permission', async () => {
    respond(200)
    renderRows([row()], OFFBOARDING_PROGRESS_ACTIONS)

    await userEvent.click(screen.getByRole('button', { name: 'Report' }))

    await waitFor(() => expect(fetchMock).toHaveBeenCalledTimes(1))
    const [url, init] = fetchMock.mock.calls[0]
    expect(url).toBe('/api/ExecGetOffboardingReportPdf')
    expect(JSON.parse(init.body)).toEqual({
      tenantFilter: 'contoso.com',
      TaskId: 'task-1',
    })
    await waitFor(() => expect(URL.createObjectURL).toHaveBeenCalled())
    expect(screen.queryByRole('alert')).toBeNull()
  })

  it('cannot be requested while the offboarding is still running', () => {
    renderRows([row({ Status: 'running' })], OFFBOARDING_PROGRESS_ACTIONS)

    expect(screen.getByRole('button', { name: 'Report' })).toBeDisabled()
  })

  it('tells the technician the record expired when the server no longer has it', async () => {
    respond(404)
    renderRows([row()], OFFBOARDING_PROGRESS_ACTIONS)

    await userEvent.click(screen.getByRole('button', { name: 'Report' }))

    expect(await screen.findByRole('alert')).toHaveTextContent(
      /kept for 30 days/
    )
  })

  it('tells the technician to wait when the server says the run has not finished', async () => {
    respond(400)
    renderRows([row()], OFFBOARDING_PROGRESS_ACTIONS)

    await userEvent.click(screen.getByRole('button', { name: 'Report' }))

    expect(await screen.findByRole('alert')).toHaveTextContent(
      /has not finished yet/
    )
  })

  it('renders rows that have no task, such as BEC remediation progress', () => {
    renderRows([row({ TaskId: undefined, Source: 'BECRemediation' })])

    expect(screen.getByText('Disable sign in')).toBeInTheDocument()
    expect(screen.queryByRole('alert')).toBeNull()
  })

  it('is not offered on onboarding rows, which have no report', () => {
    renderRows([row({ Source: 'Onboarding' })], ONBOARDING_PROGRESS_ACTIONS)

    expect(screen.queryByRole('button', { name: 'Report' })).toBeNull()
  })
})
