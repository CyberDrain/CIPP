import React, { useState } from 'react'
import { describe, it, expect, vi } from 'vitest'
import { screen } from '@testing-library/react'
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
import { CippGDAPTenantSetup } from '../../../src/components/CippWizard/CippGDAPTenantSetup'
import { CippWizardConfirmation } from '../../../src/components/CippWizard/CippWizardConfirmation'

const steps = [
  { description: 'GDAP Setup', component: CippGDAPTenantSetup },
  { description: 'Confirmation', component: CippWizardConfirmation },
]

const invite = {
  RowKey: 'relationship-1',
  InviteUrl: 'https://invite.example.com/relationship-1',
  Reference: 'Created via Setup Wizard',
}

// Like the real mutation, the answer is gone when the step is mounted again.
const useInviteCall = () => {
  const [data, setData] = useState()
  return postResult({
    isSuccess: Boolean(data),
    data,
    mutate: () => setData({ data: { Invite: invite } }),
    reset: () => setData(undefined),
  })
}

describe('CippGDAPTenantSetup', () => {
  it('keeps the invite link and the accepted tick after Back, until a different invite is asked for', async () => {
    api.get = getResult({ data: { Results: [{ TemplateId: 'CIPP Defaults' }] } })
    api.post = useInviteCall
    const user = userEvent.setup()
    renderWithProviders(
      <CippWizard
        steps={steps}
        postUrl="/api/ExecCombinedSetup"
        initialState={{ gdapTemplate: { label: 'CIPP Defaults', value: [] } }}
      />
    )

    await user.click(screen.getByRole('button', { name: 'Generate Invite URL' }))
    expect(await screen.findByRole('link', { name: invite.InviteUrl })).toBeInTheDocument()
    expect(screen.getByRole('button', { name: 'Next Step' })).toBeDisabled()
    await user.click(screen.getByRole('checkbox'))
    await user.click(screen.getByRole('button', { name: 'Next Step' }))
    await user.click(await screen.findByRole('button', { name: 'Back' }))

    expect(screen.getByRole('link', { name: invite.InviteUrl })).toBeInTheDocument()
    expect(screen.getByRole('checkbox')).toBeChecked()
    expect(screen.getByRole('button', { name: 'Next Step' })).toBeEnabled()

    await user.click(screen.getByRole('button', { name: 'Create a different invite' }))
    await user.click(screen.getByRole('button', { name: 'Generate Invite URL' }))
    expect(await screen.findByRole('link', { name: invite.InviteUrl })).toBeInTheDocument()
    expect(screen.getByRole('checkbox')).not.toBeChecked()
    expect(screen.getByRole('button', { name: 'Next Step' })).toBeDisabled()
  })
})
