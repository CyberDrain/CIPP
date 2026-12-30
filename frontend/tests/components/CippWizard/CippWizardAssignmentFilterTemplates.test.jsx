import React from 'react'
import { describe, it, expect, vi, beforeEach } from 'vitest'
import { screen, waitFor } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { renderWithProviders } from '../../test-utils'
import { api, paginatedResult, postResult } from '../../mocks/api-call'

vi.mock('../../../src/api/ApiCall', async () =>
  (await import('../../mocks/api-call')).apiCallMock()
)
vi.mock('../../../src/components/CippTable/CippDataTable', () => ({
  CippDataTable: () => null,
}))

import { CippWizard } from '../../../src/components/CippWizard/CippWizard'
import { CippWizardAssignmentFilterTemplates } from '../../../src/components/CippWizard/CippWizardAssignmentFilterTemplates'
import { CippWizardConfirmation } from '../../../src/components/CippWizard/CippWizardConfirmation'

const template = (GUID, displayName) => ({
  GUID,
  displayName,
  description: `${displayName} description`,
  platform: 'windows10AndLater',
  rule: `(device.model -eq "${displayName}")`,
  assignmentFilterManagementType: 'devices',
})

const steps = [
  { title: 'Step 1', component: CippWizardAssignmentFilterTemplates },
  { title: 'Step 2', component: CippWizardConfirmation },
]

const nameField = () =>
  screen.getByRole('textbox', { name: /Filter Display Name/ })
const ruleField = () => screen.getByRole('textbox', { name: /Filter Rule/ })

const pick = async (user, label) => {
  await user.click(screen.getByRole('combobox', { name: 'Choose a Template' }))
  await user.click(
    await screen.findByRole('option', { name: new RegExp(label) })
  )
}

const goToConfirmationAndBack = async (user) => {
  await user.click(screen.getByRole('button', { name: 'Next Step' }))
  await user.click(await screen.findByRole('button', { name: 'Back' }))
}

describe('CippWizardAssignmentFilterTemplates', () => {
  let post

  beforeEach(() => {
    post = postResult()
    api.paginated = paginatedResult([], {
      data: {
        pages: [[template('guid-1', 'First'), template('guid-2', 'Second')]],
      },
    })
    api.post = () => post
  })

  it('keeps and submits the edited name and rule after Back, and loads a template picked later', async () => {
    const user = userEvent.setup()
    renderWithProviders(
      <CippWizard steps={steps} postUrl="/api/AddAssignmentFilter" />
    )

    await pick(user, 'First')
    await waitFor(() => expect(nameField()).toHaveValue('First'))
    await user.clear(nameField())
    await user.type(nameField(), 'My name')
    await user.clear(ruleField())
    await user.type(ruleField(), 'My rule')
    await goToConfirmationAndBack(user)

    expect(nameField()).toHaveValue('My name')
    expect(ruleField()).toHaveValue('My rule')

    await user.click(screen.getByRole('button', { name: 'Next Step' }))
    await user.click(await screen.findByRole('button', { name: 'Submit' }))
    await waitFor(() => expect(post.mutate).toHaveBeenCalledTimes(1))
    expect(post.mutate.mock.calls[0][0].data).toMatchObject({
      displayName: 'My name',
      rule: 'My rule',
    })

    await user.click(screen.getByRole('button', { name: 'Back' }))
    await pick(user, 'Second')
    await waitFor(() => expect(nameField()).toHaveValue('Second'))
    expect(ruleField()).toHaveValue('(device.model -eq "Second")')

    await user.clear(nameField())
    await user.click(screen.getByLabelText('Clear'))
    await pick(user, 'Second')
    await waitFor(() => expect(nameField()).toHaveValue('Second'))
  })
})
