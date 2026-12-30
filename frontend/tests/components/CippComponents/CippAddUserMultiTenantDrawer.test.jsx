import React from 'react'
import { describe, it, expect, vi, beforeEach } from 'vitest'
import { screen, waitFor } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { renderWithProviders } from '../../test-utils'
import { CippAddUserMultiTenantDrawer } from '../../../src/components/CippComponents/CippAddUserMultiTenantDrawer'
import { ApiGetCall, ApiPostCall } from '../../../src/api/ApiCall'

vi.mock('../../../src/api/ApiCall', () => ({
  ApiGetCall: vi.fn(() => ({
    isSuccess: false,
    isFetching: false,
    data: undefined,
  })),
  ApiPostCall: vi.fn(),
  ApiGetCallWithPagination: vi.fn(() => ({
    isSuccess: false,
    isFetching: false,
    data: undefined,
    fetchNextPage: vi.fn(),
  })),
}))
vi.mock('../../../src/components/CippComponents/CippApiResults', () => ({
  CippApiResults: () => null,
}))
vi.mock('../../../src/components/CippTable/CippDataTable', () => ({
  CippDataTable: () => null,
  default: () => null,
}))
vi.mock('../../../src/components/CippFormPages/CippJSONView', () => ({
  default: () => null,
}))
vi.mock('../../../src/components/CippComponents/CippOffCanvas', () => ({
  CippOffCanvas: ({ visible, children, footer }) =>
    visible ? (
      <div>
        {children}
        {footer}
      </div>
    ) : null,
}))
// The picker itself is covered elsewhere; this stands in with the option shape it emits.
vi.mock(
  '../../../src/components/CippComponents/CippFormTenantSelector',
  () => ({
    CippFormTenantSelector: ({ formControl, name }) => (
      <button
        onClick={() =>
          formControl.setValue(
            name,
            [
              {
                value: 'contoso.com',
                type: 'Tenant',
                addedFields: {
                  defaultDomainName: 'contoso.com',
                  initialDomainName: 'contoso.onmicrosoft.com',
                },
              },
              {
                value: 'fabrikam.com',
                type: 'Tenant',
                addedFields: {
                  defaultDomainName: 'fabrikam.com',
                  initialDomainName: 'fabrikam.onmicrosoft.com',
                },
              },
            ],
            { shouldValidate: true }
          )
        }
      >
        pick-tenants
      </button>
    ),
  })
)

let mutateSpy

beforeEach(() => {
  mutateSpy = vi.fn()
  ApiGetCall.mockImplementation(() => ({
    isSuccess: false,
    isFetching: false,
    data: undefined,
  }))
  ApiPostCall.mockImplementation(() => ({
    isPending: false,
    isSuccess: false,
    mutate: mutateSpy,
    reset: vi.fn(),
  }))
})

async function fillAndSubmit(user, { initialDomain = false } = {}) {
  renderWithProviders(<CippAddUserMultiTenantDrawer />)
  await user.click(screen.getByRole('button', { name: 'Add User' }))
  await user.click(screen.getByRole('button', { name: 'pick-tenants' }))
  await user.type(
    screen.getByRole('textbox', { name: 'Display Name' }),
    'Adele Vance'
  )
  await user.type(screen.getByRole('textbox', { name: 'Username' }), 'adelev')
  if (initialDomain)
    await user.click(screen.getByLabelText(/onmicrosoft\.com domain/i))
  const submit = screen.getByRole('button', { name: /create users/i })
  await waitFor(() => expect(submit).toBeEnabled())
  await user.click(submit)
  await waitFor(() => expect(mutateSpy).toHaveBeenCalledTimes(1))
  return mutateSpy.mock.calls[0][0]
}

describe('CippAddUserMultiTenantDrawer', () => {
  it('sends one AddUser request per tenant on its default domain', async () => {
    const call = await fillAndSubmit(userEvent.setup())
    expect(call.url).toBe('/api/AddUser')
    expect(call.bulkRequest).toBe(true)
    expect(
      call.data.map((d) => [d.tenantFilter, d.PrimDomain.value, d.username])
    ).toEqual([
      ['contoso.com', 'contoso.com', 'adelev'],
      ['fabrikam.com', 'fabrikam.com', 'adelev'],
    ])
    expect(call.data[0]).not.toHaveProperty('tenants')
    expect(call.data[0]).not.toHaveProperty('domainType')
  })

  it('uses each tenant .onmicrosoft.com domain when picked', async () => {
    const call = await fillAndSubmit(userEvent.setup(), { initialDomain: true })
    expect(call.data.map((d) => d.PrimDomain.value)).toEqual([
      'contoso.onmicrosoft.com',
      'fabrikam.onmicrosoft.com',
    ])
  })

  it('shows an inline warning alert when a selected tenant is hybrid (case-insensitive)', async () => {
    ApiGetCall.mockImplementation(({ url }) =>
      url === '/api/ListDBCache'
        ? {
            isSuccess: true,
            isFetching: false,
            data: {
              Results: [
                { Tenant: 'CONTOSO.COM', onPremisesSyncEnabled: true },
                { Tenant: 'fabrikam.com', onPremisesSyncEnabled: false },
              ],
            },
          }
        : { isSuccess: false, isFetching: false, data: undefined }
    )

    const user = userEvent.setup()
    renderWithProviders(<CippAddUserMultiTenantDrawer />)
    await user.click(screen.getByRole('button', { name: 'Add User' }))
    await user.click(screen.getByRole('button', { name: 'pick-tenants' }))

    expect(screen.getByText(/Directory synchronisation/i)).toBeInTheDocument()
    expect(screen.getByText(/contoso\.com/i)).toBeInTheDocument()
    expect(screen.queryByText(/fabrikam\.com/i)).not.toBeInTheDocument()
  })
})
