import React from 'react'
import { describe, it, expect, vi, beforeEach } from 'vitest'
import { fireEvent, screen, waitFor } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { renderWithProviders } from '../../test-utils'
import { api, getResult, postResult } from '../../mocks/api-call'

vi.mock('../../../src/api/ApiCall', async () =>
  (await import('../../mocks/api-call')).apiCallMock()
)
vi.mock('../../../src/hooks/use-settings', () => ({
  useSettings: () => ({ currentTenant: 'contoso.com', usageLocation: 'US' }),
}))
// Heavy pickers that take no part in going back.
vi.mock(
  '../../../src/components/CippComponents/CippFormLicenseSelector',
  () => ({
    CippFormLicenseSelector: () => null,
    getLicenseOptionLabel: (sku) => sku.skuId,
    licenseRequestData: {},
  })
)
vi.mock('../../../src/components/CippComponents/CippFormUserSelector', () => ({
  CippFormUserSelector: () => null,
}))
vi.mock(
  '../../../src/components/CippComponents/CippFormDomainSelector',
  () => ({ CippFormDomainSelector: () => null })
)
vi.mock('../../../src/components/CippWizard/CippWizardOnboardingSetup', () => ({
  SETUP_FIELD: 'HIDDEN_setup',
  CippWizardOnboardingSetup: () => null,
}))
vi.mock('../../../src/components/CippTable/CippDataTable', () => ({
  CippDataTable: () => null,
}))

import { CippWizard } from '../../../src/components/CippWizard/CippWizard'
import { CippWizardOnboardingAddUser } from '../../../src/components/CippWizard/CippWizardOnboardingAddUser'
import { CippWizardStepButtons } from '../../../src/components/CippWizard/CippWizardStepButtons'

const template = (GUID, jobTitle, defaultForTenant = false) => ({
  GUID,
  templateName: `Template ${GUID}`,
  jobTitle,
  defaultForTenant,
  usernameFormat: '%FirstName%.%LastName%',
})

const tenant = (value) => ({ label: value, value })

const TenantStep = (props) => (
  <>
    {['contoso.com', 'fabrikam.com'].map((name) => (
      <button
        key={name}
        onClick={() => props.formControl.setValue('tenantFilter', tenant(name))}
      >
        {name}
      </button>
    ))}
    <CippWizardStepButtons {...props} />
  </>
)

const steps = [
  { title: 'Step 1', component: TenantStep },
  { title: 'Step 2', component: CippWizardOnboardingAddUser },
]

const field = (name) => screen.getByRole('textbox', { name })
const type = (name, value) =>
  fireEvent.change(field(name), { target: { value } })
const goBackAndForth = async (user) => {
  await user.click(screen.getByRole('button', { name: 'Back' }))
  await user.click(await screen.findByRole('button', { name: 'Next Step' }))
}

describe('CippWizardOnboardingAddUser - going back', () => {
  let post

  beforeEach(() => {
    // jsdom has no scrollIntoView; the step scrolls to its results after a submit.
    Element.prototype.scrollIntoView = vi.fn()
    post = postResult()
    api.post = () => post
    const templates = getResult({
      data: [
        template('A', 'Default title', true),
        template('B', 'Other title'),
      ],
    })
    const empty = getResult({ data: [] })
    api.get = ({ url }) =>
      url?.startsWith('/api/ListNewUserDefaults') ? templates : empty
  })

  const openStep = async () => {
    renderWithProviders(
      <CippWizard
        steps={steps}
        initialStep={1}
        initialState={{ tenantFilter: tenant('contoso.com') }}
      />
    )
    await waitFor(() => expect(field('Job Title')).toHaveValue('Default title'))
  }

  it('keeps and submits what was entered, and still loads a template picked later', async () => {
    const user = userEvent.setup()
    await openStep()
    type('First Name', 'Pat')
    type('Last Name', 'Doe')
    await waitFor(() => expect(field(/^Username/)).toHaveValue('pat.doe'))
    type(/^Display Name/, 'Typed name')
    type('Job Title', 'Typed title')

    await goBackAndForth(user)

    // Long enough for the debounced name to fill in the display name again.
    await new Promise((resolve) => setTimeout(resolve, 400))
    expect(field('First Name')).toHaveValue('Pat')
    expect(field('Last Name')).toHaveValue('Doe')
    expect(field(/^Username/)).toHaveValue('pat.doe')
    expect(field(/^Display Name/)).toHaveValue('Typed name')
    expect(field('Job Title')).toHaveValue('Typed title')

    await user.click(screen.getByRole('button', { name: 'Submit' }))
    await waitFor(() => expect(post.mutate).toHaveBeenCalledTimes(1))
    expect(
      post.mutate.mock.calls[0][0].data.Fixes[0].Params.User
    ).toMatchObject({
      givenName: 'Pat',
      displayName: 'Typed name',
      jobTitle: 'Typed title',
    })

    await user.click(screen.getByRole('combobox', { name: /User Template/ }))
    await user.click(await screen.findByRole('option', { name: 'Template B' }))
    await waitFor(() => expect(field('Job Title')).toHaveValue('Other title'))
    expect(field('First Name')).toHaveValue('Pat')
  }, 30000)

  it('keeps what was entered for a tenant while another one is looked at', async () => {
    const user = userEvent.setup()
    await openStep()
    type('First Name', 'Pat')
    await user.click(screen.getByRole('button', { name: 'Back' }))
    await user.click(screen.getByRole('button', { name: 'fabrikam.com' }))
    await user.click(screen.getByRole('button', { name: 'Next Step' }))
    expect(
      screen.queryByRole('textbox', { name: 'First Name' })
    ).not.toBeInTheDocument()

    await user.click(screen.getByRole('button', { name: 'Back' }))
    await user.click(screen.getByRole('button', { name: 'contoso.com' }))
    await user.click(screen.getByRole('button', { name: 'Next Step' }))

    expect(field('First Name')).toHaveValue('Pat')
  })

  it('does not keep a typed password', async () => {
    const user = userEvent.setup()
    await openStep()
    await user.click(
      screen.getByRole('switch', { name: 'Create password manually' })
    )
    fireEvent.change(screen.getByLabelText('Password', { selector: 'input' }), {
      target: { value: 'typed-secret' },
    })

    await goBackAndForth(user)

    expect(
      screen.getByRole('switch', { name: 'Create password manually' })
    ).toBeChecked()
    expect(
      screen.getByLabelText('Password', { selector: 'input' })
    ).toHaveValue('')
  })

  it('starts the next user with a fresh form after a submit', async () => {
    const user = userEvent.setup()
    post.mutate.mockImplementation((_, options) => options.onSuccess())
    await openStep()
    type('First Name', 'Pat')
    type('Last Name', 'Doe')
    await waitFor(() => expect(field(/^Username/)).toHaveValue('pat.doe'))
    type('Job Title', 'Typed title')
    await user.click(screen.getByRole('button', { name: 'Submit' }))
    await waitFor(() => expect(post.mutate).toHaveBeenCalledTimes(1))

    await goBackAndForth(user)

    await waitFor(() => expect(field('Job Title')).toHaveValue('Default title'))
    expect(field('First Name')).toHaveValue('')
  })
})
