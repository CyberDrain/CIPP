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
import { CippCertificateAuthStep } from '../../../src/components/CippWizard/CippCertificateAuthStep'
import { CippWizardConfirmation } from '../../../src/components/CippWizard/CippWizardConfirmation'

const steps = [
  { description: 'Certificate Authentication', component: CippCertificateAuthStep },
  { description: 'Confirmation', component: CippWizardConfirmation },
]

const certificateSwitch = () => screen.getByRole('switch', { name: /Use certificate/ })

describe('CippCertificateAuthStep', () => {
  it('starts on the current state, then keeps and submits the choice after Back', async () => {
    const post = postResult()
    api.post = () => post
    const flags = getResult({
      isFetched: true,
      data: [{ Id: 'CertificateAuthentication', Enabled: true }],
    })
    const certificate = getResult({ data: {} })
    api.get = ({ url }) => (url === '/api/ListFeatureFlags' ? flags : certificate)
    const user = userEvent.setup()
    renderWithProviders(<CippWizard steps={steps} postUrl="/api/ExecCombinedSetup" />)

    await waitFor(() => expect(certificateSwitch()).toBeChecked())
    await user.click(certificateSwitch())
    await user.click(screen.getByRole('button', { name: 'Next Step' }))
    await user.click(await screen.findByRole('button', { name: 'Back' }))
    expect(certificateSwitch()).not.toBeChecked()

    await user.click(screen.getByRole('button', { name: 'Next Step' }))
    await user.click(await screen.findByRole('button', { name: 'Submit' }))
    await waitFor(() => expect(post.mutate).toHaveBeenCalledTimes(1))
    expect(post.mutate.mock.calls[0][0].data.certificateAuth).toBe(false)
  })
})
