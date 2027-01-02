import React from 'react'
import { describe, it, expect, vi, beforeEach } from 'vitest'
import { screen, fireEvent } from '@testing-library/react'
import { useForm } from 'react-hook-form'
import { renderWithProviders } from '../../test-utils'

vi.mock('../../../src/api/ApiCall', async () =>
  (await import('../../mocks/api-call')).apiCallMock()
)
import { api, getResult, postResult } from '../../mocks/api-call'

vi.mock('../../../src/components/CippComponents/CippForwardingSection', () => ({
  default: () => null,
}))

import CippExchangeSettingsForm from '../../../src/components/CippFormPages/CippExchangeSettingsForm'

// Identity is a display-style name here, which Exchange can match to more than one mailbox
const currentSettings = {
  Mailbox: [
    {
      Identity: 'Info',
      ExchangeGuid: '11111111-2222-3333-4444-555555555555',
      UserPrincipalName: 'info@contoso.com',
      RecipientLimits: 500,
    },
  ],
}

const Harness = () => {
  const formControl = useForm({
    mode: 'onChange',
    defaultValues: {
      attributeRows: [
        {
          attribute: { label: 'Custom Attribute 1', value: 'CustomAttribute1' },
          value: 'Sales',
        },
      ],
      recipientLimits: { MaxRecipients: 250 },
    },
  })
  return (
    <CippExchangeSettingsForm
      formControl={formControl}
      currentSettings={currentSettings}
      userId="user-id"
    />
  )
}

describe('CippExchangeSettingsForm', () => {
  beforeEach(() => {
    api.get = getResult({ data: { Results: [] } })
    api.post = postResult()
  })

  it.each([
    [
      'Custom Attributes',
      '/api/ExecSetMailboxCustomAttributes',
      { CustomAttribute1: 'Sales' },
    ],
    [
      'Recipient Limits',
      '/api/ExecSetRecipientLimits',
      { recipientLimit: 250 },
    ],
  ])(
    'targets the mailbox by ExchangeGuid when saving %s',
    async (section, url, values) => {
      renderWithProviders(<Harness />)
      fireEvent.click(screen.getByText(section))
      const submit = await screen.findByRole('button', { name: 'Submit' })
      await vi.waitFor(() => expect(submit).toBeEnabled())
      fireEvent.click(submit)

      expect(api.post.mutate).toHaveBeenCalledTimes(1)
      const request = api.post.mutate.mock.calls[0][0]
      expect(request.url).toBe(url)
      expect(request.data).toMatchObject({
        Identity: '11111111-2222-3333-4444-555555555555',
        userid: 'info@contoso.com',
        ...values,
      })
    }
  )
})
