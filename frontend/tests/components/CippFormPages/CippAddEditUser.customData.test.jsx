import React, { useEffect } from 'react'
import { describe, it, expect, vi } from 'vitest'
import { screen, waitFor, fireEvent } from '@testing-library/react'
import { useForm } from 'react-hook-form'
import { renderWithProviders } from '../../test-utils'
import { api, getResult } from '../../mocks/api-call'
import CippAddEditUser from '../../../src/components/CippFormPages/CippAddEditUser'

vi.mock('../../../src/api/ApiCall', async () =>
  (await import('../../mocks/api-call')).apiCallMock()
)
vi.mock(
  '../../../src/components/CippComponents/CippFormLicenseSelector',
  () => ({
    CippFormLicenseSelector: () => null,
    default: () => null,
    getLicenseOptionLabel: (sku) => sku.skuId,
    licenseRequestData: {},
  })
)
vi.mock(
  '../../../src/components/CippComponents/CippFormDomainSelector',
  () => ({ CippFormDomainSelector: () => null, default: () => null })
)

const empty = getResult({ data: [] })
const mappings = getResult({
  data: {
    Results: [
      {
        manualEntryFieldLabel: 'Has badge',
        customDataAttribute: {
          value: 'ext_test.hasBadge',
          addedFields: { dataType: 'Boolean' },
        },
      },
    ],
  },
})
api.get = (opts) =>
  opts?.url?.startsWith('/api/ListCustomDataMappings') ? mappings : empty

let form
function EditUser({ user }) {
  const formControl = useForm({ defaultValues: { id: 'u1', ...user } })
  useEffect(() => {
    form = formControl
  }, [formControl])
  return (
    <CippAddEditUser
      formControl={formControl}
      formType="edit"
      userSettingsDefaults={{}}
    />
  )
}
const entered = () => form.getValues('customData.ext_test.hasBadge')

describe('CippAddEditUser - yes/no custom data on Edit User', () => {
  it.each([
    ['on', { ext_test: { hasBadge: true } }, true],
    ['off', { ext_test: { hasBadge: false } }, false],
    ['no value', {}, null],
  ])('keeps a stored %s until the switch is used', async (_, user, stored) => {
    renderWithProviders(<EditUser user={user} />)
    const field = await screen.findByLabelText('Has badge')
    await waitFor(() => expect(entered()).toBe(stored))
    expect(field.checked).toBe(stored === true)

    fireEvent.click(field)
    expect(entered()).toBe(stored !== true)
  })
})
