import React from 'react'
import { describe, it, expect, vi } from 'vitest'
import { screen, waitFor } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { renderWithProviders } from '../../test-utils'
import { api, getResult, postResult } from '../../mocks/api-call'

vi.mock('../../../src/api/ApiCall', async () =>
  (await import('../../mocks/api-call')).apiCallMock()
)
vi.mock('../../../src/components/CippTable/CippDataTable', () => ({
  CippDataTable: () => null,
}))

import { CippWizard } from '../../../src/components/CippWizard/CippWizard'
import { CippNotificationsStep } from '../../../src/components/CippWizard/CippNotificationsStep'
import { CippWizardConfirmation } from '../../../src/components/CippWizard/CippWizardConfirmation'

const steps = [
  { description: 'Notifications', component: CippNotificationsStep },
  { description: 'Confirmation', component: CippWizardConfirmation },
]

const emailField = () => screen.getByRole('textbox', { name: /Email Addresses/ })

describe('CippNotificationsStep', () => {
  it.each([
    ['no saved address', undefined],
    ['a saved address', 'saved@example.com'],
  ])('keeps and submits the typed address after Back with %s', async (_, email) => {
    const post = postResult()
    api.post = () => post
    api.get = getResult({
      data: { email, logsToInclude: ['None'], Severity: ['Alert'] },
      dataUpdatedAt: 1,
    })
    const user = userEvent.setup()
    renderWithProviders(<CippWizard steps={steps} postUrl="/api/ExecCombinedSetup" />)

    await waitFor(() => expect(emailField()).toHaveValue(email ?? ''))
    await user.clear(emailField())
    await user.type(emailField(), 'typed@example.com')
    await user.click(screen.getByRole('button', { name: 'Next Step' }))
    await user.click(await screen.findByRole('button', { name: 'Back' }))
    expect(emailField()).toHaveValue('typed@example.com')

    await user.click(screen.getByRole('button', { name: 'Next Step' }))
    await user.click(await screen.findByRole('button', { name: 'Submit' }))
    await waitFor(() => expect(post.mutate).toHaveBeenCalledTimes(1))
    expect(post.mutate.mock.calls[0][0].data.email).toBe('typed@example.com')
  })
})
