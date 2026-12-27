import React, { useEffect } from 'react'
import { describe, it, expect, vi, beforeEach } from 'vitest'
import { screen, waitFor, act } from '@testing-library/react'
import { useForm } from 'react-hook-form'
import { renderWithProviders } from '../../test-utils'
import CippAddEditUser from '../../../src/components/CippFormPages/CippAddEditUser'
import { ApiGetCall } from '../../../src/api/ApiCall'

vi.mock('../../../src/api/ApiCall', () => ({
  ApiGetCall: vi.fn(),
  ApiPostCall: vi.fn(() => ({
    mutate: vi.fn(),
    isPending: false,
    isSuccess: false,
    isError: false,
  })),
  ApiGetCallWithPagination: vi.fn(() => ({
    isSuccess: false,
    isFetching: false,
    isError: false,
    data: undefined,
    fetchNextPage: vi.fn(),
    refetch: vi.fn(),
  })),
}))

// The licence picker pulls in the 2.2 MB M365Licenses dataset, so it is stubbed and the field is
// driven through setValue, which is what the picker's onChange does.
vi.mock(
  '../../../src/components/CippComponents/CippFormLicenseSelector',
  () => ({
    CippFormLicenseSelector: () => (
      <div data-testid="CippFormLicenseSelector" />
    ),
    getLicenseOptionLabel: (sku) =>
      `${sku.skuPartNumber} (${sku.availableUnits} available)`,
    licenseRequestData: {},
    default: () => <div data-testid="CippFormLicenseSelector" />,
  })
)
vi.mock('../../../src/components/CippComponents/CippFormUserSelector', () => ({
  CippFormUserSelector: () => <div data-testid="CippFormUserSelector" />,
  default: () => <div data-testid="CippFormUserSelector" />,
}))
vi.mock(
  '../../../src/components/CippComponents/CippFormDomainSelector',
  () => ({
    CippFormDomainSelector: () => <div data-testid="CippFormDomainSelector" />,
    default: () => <div data-testid="CippFormDomainSelector" />,
  })
)
vi.mock('../../../src/components/CippTable/CippDataTable', () => ({
  CippDataTable: () => <div data-testid="CippDataTable" />,
  default: () => <div data-testid="CippDataTable" />,
}))

const E3 = { label: 'Microsoft 365 E3', value: 'sku-e3' }
const VISIO = { label: 'Visio Plan 2', value: 'sku-visio' }

let formApi = null
function Harness({ defaultValues = {}, formType = 'edit' }) {
  const formControl = useForm({ mode: 'onChange', defaultValues })
  useEffect(() => {
    formApi = formControl
  }, [formControl])
  return (
    <CippAddEditUser
      formControl={formControl}
      formType={formType}
      userSettingsDefaults={{ userAttributes: [] }}
    />
  )
}

const setLicenses = (licenses) =>
  act(() => {
    formApi.setValue('licenses', licenses, { shouldDirty: true })
  })

describe('CippAddEditUser - removing the last license', () => {
  beforeEach(() => {
    vi.clearAllMocks()
    formApi = null
    ApiGetCall.mockImplementation(() => ({
      isSuccess: true,
      isFetching: false,
      data: [],
      refetch: vi.fn(),
    }))
  })

  it('turns on Remove all licenses when the last license is cleared', async () => {
    renderWithProviders(<Harness defaultValues={{ licenses: [E3] }} />)
    await waitFor(() => expect(formApi).not.toBeNull())

    await setLicenses([])

    await waitFor(() =>
      expect(formApi.getValues('removeLicenses')).toBe(true)
    )
    expect(
      screen.getByText(/All licenses will be removed from this user/i)
    ).toBeInTheDocument()
  })

  it('leaves the switch alone while other licenses remain', async () => {
    renderWithProviders(<Harness defaultValues={{ licenses: [E3, VISIO] }} />)
    await waitFor(() => expect(formApi).not.toBeNull())

    await setLicenses([E3])

    await waitFor(() => expect(formApi.getValues('licenses')).toEqual([E3]))
    expect(formApi.getValues('removeLicenses')).toBeFalsy()
  })

  it('turns the switch back off when a license is added back', async () => {
    renderWithProviders(<Harness defaultValues={{ licenses: [E3] }} />)
    await waitFor(() => expect(formApi).not.toBeNull())

    await setLicenses([])
    await waitFor(() =>
      expect(formApi.getValues('removeLicenses')).toBe(true)
    )

    await setLicenses([VISIO])
    await waitFor(() =>
      expect(formApi.getValues('removeLicenses')).toBe(false)
    )
  })

  it('respects the operator turning the switch off again', async () => {
    renderWithProviders(<Harness defaultValues={{ licenses: [E3] }} />)
    await waitFor(() => expect(formApi).not.toBeNull())

    await setLicenses([])
    await waitFor(() =>
      expect(formApi.getValues('removeLicenses')).toBe(true)
    )

    await act(() => {
      formApi.setValue('removeLicenses', false, { shouldDirty: true })
    })

    await waitFor(() =>
      expect(screen.getByText(/Licenses will not be changed/i)).toBeInTheDocument()
    )
    expect(formApi.getValues('removeLicenses')).toBe(false)
  })

  it('does nothing for a user who had no licenses', async () => {
    renderWithProviders(<Harness defaultValues={{ licenses: [] }} />)
    await waitFor(() => expect(formApi).not.toBeNull())

    await setLicenses([])

    expect(formApi.getValues('removeLicenses')).toBeFalsy()
    expect(
      screen.queryByText(/All licenses will be removed/i)
    ).not.toBeInTheDocument()
  })

  it('does nothing on the add form', async () => {
    renderWithProviders(
      <Harness formType="add" defaultValues={{ licenses: [E3] }} />
    )
    await waitFor(() => expect(formApi).not.toBeNull())

    await setLicenses([])

    expect(formApi.getValues('removeLicenses')).toBeFalsy()
  })
})

describe('CippAddEditUser - licence counts from a template', () => {
  const mockApis = (availableUnits) =>
    ApiGetCall.mockImplementation(({ url }) => ({
      isSuccess: true,
      isFetching: false,
      data:
        url === '/api/ListLicenses'
          ? [{ skuId: 'sku-e3', skuPartNumber: 'E3', availableUnits }]
          : url === '/api/ListExtensionsConfig'
            ? { Sherweb: { Enabled: true } }
            : [],
      refetch: vi.fn(),
    }))

  beforeEach(() => {
    vi.clearAllMocks()
    formApi = null
  })

  it('shows the current count and offers a purchase when none are left', async () => {
    mockApis(0)
    renderWithProviders(<Harness formType="add" />)
    await waitFor(() => expect(formApi).not.toBeNull())

    await setLicenses([{ label: 'E3 (12 available)', value: 'sku-e3' }])

    await waitFor(() =>
      expect(formApi.getValues('licenses')).toEqual([
        { label: 'E3 (0 available)', value: 'sku-e3' },
      ])
    )
    expect(
      screen.getByText('0 Licences available. Purchase new licence?')
    ).toBeInTheDocument()
  })

  it('offers no purchase on edit for a licence the user already holds', async () => {
    mockApis(0)
    renderWithProviders(
      <Harness formType="edit" defaultValues={{ licenses: [E3] }} />
    )
    await waitFor(() => expect(formApi).not.toBeNull())

    await waitFor(() =>
      expect(formApi.getValues('licenses')[0].label).toBe('E3 (0 available)')
    )
    expect(
      screen.queryByText('0 Licences available. Purchase new licence?')
    ).not.toBeInTheDocument()
  })

  it('offers no purchase when the saved count was 0 but seats are free now', async () => {
    mockApis(5)
    renderWithProviders(<Harness formType="add" />)
    await waitFor(() => expect(formApi).not.toBeNull())

    await setLicenses([{ label: 'E3 (0 available)', value: 'sku-e3' }])

    await waitFor(() =>
      expect(formApi.getValues('licenses')[0].label).toBe('E3 (5 available)')
    )
    expect(
      screen.queryByText('0 Licences available. Purchase new licence?')
    ).not.toBeInTheDocument()
  })
})
