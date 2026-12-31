import React from 'react'
import { describe, it, expect, vi, beforeEach } from 'vitest'
import { render, screen, waitFor } from '@testing-library/react'
import { Controller, useForm, useFormState } from 'react-hook-form'

const api = vi.hoisted(() => ({ results: undefined }))
// Real Controller, so react-hook-form's own rule handling is what decides validity.
vi.mock('../../../src/components/CippComponents/CippFormComponent', () => ({
  default: ({ name, formControl, validators, defaultValue, helperText }) => (
    <>
      <Controller
        name={name}
        control={formControl.control}
        defaultValue={defaultValue || ''}
        rules={validators}
        render={({ field }) => <input aria-label={name} {...field} />}
      />
      {helperText && <span>{helperText}</span>}
    </>
  ),
}))
vi.mock('../../../src/api/ApiCall', () => ({
  ApiGetCall: () => ({ data: api.results && { Results: api.results } }),
  ApiPostCall: () => ({}),
}))
vi.mock('../../../src/hooks/use-settings', () => ({
  useSettings: () => ({ currentTenant: 'contoso.com' }),
}))

import { CippDeployVariableField } from '../../../src/components/CippComponents/CippPolicyDeployDrawer'

const tenant = {
  value: 'contoso.com',
  addedFields: { defaultDomainName: 'contoso.com' },
}

const Harness = () => {
  const formControl = useForm({ mode: 'onChange' })
  const { isValid } = useFormState({ control: formControl.control })
  return (
    <>
      <CippDeployVariableField
        tenant={tenant}
        placeholder="edgesignindomains"
        formControl={formControl}
      />
      <span>{isValid ? 'valid' : 'invalid'}</span>
    </>
  )
}

beforeEach(() => {
  api.results = undefined
})

describe('Deploy Policy variable field', () => {
  it('can be left blank once the tenant saved value loads, and shows it', async () => {
    const { rerender } = render(<Harness />)
    await waitFor(() => expect(screen.getByText('invalid')).toBeTruthy())

    api.results = [
      { Name: 'EdgeSignInDomains', Type: 'custom', Value: '%defaultdomain%' },
    ]
    rerender(<Harness />)

    await waitFor(() => expect(screen.getByText('valid')).toBeTruthy())
    expect(
      screen.getByText('Leave blank to use the saved value: %defaultdomain%')
    ).toBeTruthy()
  })

  it('requires a value when nothing is saved', async () => {
    api.results = [{ Name: 'tenantid', Type: 'reserved', Value: 'x' }]
    render(<Harness />)

    await waitFor(() => expect(screen.getByText('invalid')).toBeTruthy())
  })
})
