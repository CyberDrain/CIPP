import React from 'react'
import { describe, it, expect, vi } from 'vitest'
import { fireEvent, screen, waitFor } from '@testing-library/react'
import axios from 'axios'
import { renderWithProviders } from '../../../test-utils'

vi.mock('axios', () => ({ default: { get: vi.fn() }, isAxiosError: () => false }))
vi.mock('../../../../src/utils/cippVersion', () => ({ buildVersionedHeaders: async () => ({}) }))
vi.mock('../../../../src/components/CippComponents/CippFormComponent', () => ({
  default: ({ formControl, name, label }) => (
    <input aria-label={label} {...formControl.register(name, { required: true })} />
  ),
}))
vi.mock('../../../../src/components/CippSettings/CippGDAP/CippGDAPTraceResults', () => ({
  CippGDAPTraceResults: ({ data }) => <div>{data ? `Result ${data.tenantName}` : 'No trace yet'}</div>,
}))

import { CippGDAPTraceDialog } from '../../../../src/components/CippSettings/CippGDAP/CippGDAPTraceDialog'

describe('GDAP trace dialog', () => {
  it('asks for nothing until a trace is submitted, then shows its result', async () => {
    axios.get.mockResolvedValue({ data: { tenantName: 'Contoso' } })
    renderWithProviders(
      <CippGDAPTraceDialog
        createDialog={{ open: true, handleClose: vi.fn() }}
        row={{ customerId: 'tenant-1' }}
      />
    )
    fireEvent.change(await screen.findByLabelText(/User Principal Name/), {
      target: { value: 'sam@partner.com' },
    })
    await waitFor(() => expect(screen.getByRole('button', { name: 'Trace' })).toBeEnabled())
    expect(axios.get).not.toHaveBeenCalled()
    expect(screen.getByText('No trace yet')).toBeInTheDocument()

    fireEvent.click(screen.getByRole('button', { name: 'Trace' }))
    expect(await screen.findByText('Result Contoso')).toBeInTheDocument()
    expect(axios.get.mock.calls[0][0]).toBe(
      '/api/ExecGDAPTrace?TenantFilter=tenant-1&UPN=sam%40partner.com'
    )
  })
})
