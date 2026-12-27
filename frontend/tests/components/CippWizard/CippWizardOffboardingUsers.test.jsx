import React, { useEffect } from 'react'
import { describe, it, expect, vi, beforeEach } from 'vitest'
import { fireEvent, screen, waitFor } from '@testing-library/react'
import { useForm } from 'react-hook-form'
import { renderWithProviders } from '../../test-utils'
import { CippWizardOffboardingUsers } from '../../../src/components/CippWizard/CippWizardOffboardingUsers'
import { ApiGetCall } from '../../../src/api/ApiCall'

// A CSV import must only ever select real users of the chosen tenant: an address that is not
// one would otherwise become an offboarding job that fails later, out of sight.

const refetch = vi.fn()
vi.mock('../../../src/api/ApiCall', () => ({
  ApiGetCall: vi.fn(() => ({ refetch })),
}))

vi.mock('../../../src/components/CippComponents/CippFormComponent', () => ({
  __esModule: true,
  default: () => <div data-testid="user-picker" />,
}))

vi.mock('../../../src/components/CippWizard/CippWizardStepButtons', () => ({
  __esModule: true,
  CippWizardStepButtons: () => <div data-testid="CippWizardStepButtons" />,
}))

let formApi = null
function Harness({ user = [] }) {
  const formControl = useForm({
    defaultValues: { tenantFilter: { value: 'contoso.com' }, user },
  })
  useEffect(() => {
    formApi = formControl
  }, [formControl])
  return (
    <CippWizardOffboardingUsers formControl={formControl} currentStep={1} />
  )
}

const upload = (csv) =>
  fireEvent.change(screen.getByLabelText('Users CSV'), {
    target: { files: [new File([csv], 'users.csv', { type: 'text/csv' })] },
  })

describe('CippWizardOffboardingUsers CSV import', () => {
  beforeEach(() => {
    refetch.mockReset()
    refetch.mockResolvedValue({
      data: {
        Results: [
          { displayName: 'Alice A', userPrincipalName: 'Alice@contoso.com' },
          { displayName: 'Bob B', userPrincipalName: 'bob@contoso.com' },
        ],
      },
    })
  })

  it('adds tenant users to the selection, drops duplicates and lists unknown rows', async () => {
    renderWithProviders(
      <Harness user={[{ label: 'Bob B', value: 'bob@contoso.com' }]} />
    )
    upload(
      'DisplayName, UserPrincipalName \nA,alice@contoso.com\nB,BOB@contoso.com\nA,alice@contoso.com\nX,ghost@other.com\n'
    )

    await waitFor(() =>
      expect(screen.getByRole('alert')).toHaveTextContent('1 user added')
    )
    expect(screen.getByRole('alert')).toHaveTextContent('ghost@other.com')
    expect(formApi.getValues('user')).toEqual([
      { label: 'Bob B', value: 'bob@contoso.com' },
      { label: 'Alice A (Alice@contoso.com)', value: 'Alice@contoso.com' },
    ])
    // $count makes the endpoint queue tenants over 8000 users and answer with no rows.
    const request = ApiGetCall.mock.calls[0][0]
    expect(request.data.tenantFilter).toBe('contoso.com')
    expect(request.data).not.toHaveProperty('$count')
  })

  it('rejects a file with a shifted row instead of offboarding whoever lands in the column', async () => {
    renderWithProviders(<Harness />)
    upload(
      'DisplayName,Manager,userPrincipalName\nSmith, Jane,bob@contoso.com,alice@contoso.com\n'
    )

    await waitFor(() =>
      expect(screen.getByRole('alert')).toHaveTextContent('Line 2')
    )
    expect(formApi.getValues('user')).toEqual([])
  })

  it('reports a user list that did not load rather than skipping every row', async () => {
    refetch.mockResolvedValue({ data: undefined })
    renderWithProviders(<Harness />)
    upload('userPrincipalName\nalice@contoso.com\n')

    await waitFor(() =>
      expect(screen.getByRole('alert')).toHaveTextContent('Could not load')
    )
    expect(formApi.getValues('user')).toEqual([])
  })

  it('rejects a file without a userPrincipalName column and leaves the selection alone', async () => {
    renderWithProviders(<Harness />)
    upload('email\nalice@contoso.com\n')

    await waitFor(() =>
      expect(screen.getByRole('alert')).toHaveTextContent(
        'userPrincipalName column'
      )
    )
    expect(refetch).not.toHaveBeenCalled()
    expect(formApi.getValues('user')).toEqual([])
  })
})
