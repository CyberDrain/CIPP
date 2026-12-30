import React from 'react'
import { describe, it, expect, vi, beforeEach } from 'vitest'
import { screen, waitFor } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { renderWithProviders } from '../test-utils'
import { api, getResult, postResult } from '../mocks/api-call'

vi.mock('../../src/api/ApiCall', async () =>
  (await import('../mocks/api-call')).apiCallMock()
)
vi.mock('next/router', () => {
  const router = { query: {}, isReady: true, push: vi.fn() }
  return { useRouter: () => router }
})
vi.mock('../../src/layouts/index', () => ({
  Layout: ({ children }) => children,
}))
vi.mock('../../src/components/CippTable/CippDataTable', () => ({
  CippDataTable: () => null,
}))
vi.mock('../../src/components/CippComponents/CippFormDomainSelector', () => ({
  CippFormDomainSelector: () => null,
}))
vi.mock('../../src/components/CippComponents/CippFormUserSelector', () => ({
  CippFormUserSelector: () => null,
}))

import Page from '../../src/pages/identity/administration/users/patch-wizard.jsx'

const pick = async (user, ...labels) => {
  await user.click(
    screen.getByRole('combobox', { name: 'Properties to update' })
  )
  for (const label of labels) {
    await user.click(await screen.findByRole('option', { name: label }))
  }
  await user.keyboard('{Escape}')
}

const chooseShowInAddressList = async (user, option) => {
  await user.click(
    screen.getByRole('combobox', { name: 'Show in Address List' })
  )
  await user.click(await screen.findByRole('option', { name: option }))
}

const openProperties = async (user) => {
  renderWithProviders(<Page />)
  await user.click(await screen.findByRole('button', { name: /Next/ }))
}

const confirm = (user) =>
  user.click(screen.getByRole('button', { name: /Next/ }))

describe('Edit Properties wizard - Show in Address List', () => {
  let post

  beforeEach(() => {
    post = postResult()
    api.get = getResult()
    api.post = () => post
    sessionStorage.setItem(
      'patchWizardUsers',
      JSON.stringify([
        { id: 'user-1', displayName: 'Jane', Tenant: 'contoso.com' },
      ])
    )
  })

  const submitted = async (user) => {
    await user.click(screen.getByRole('button', { name: 'Submit' }))
    await waitFor(() => expect(post.mutate).toHaveBeenCalledTimes(1))
    return post.mutate.mock.calls[0][0].data[0]
  }

  it('sends the No shown on the confirmation, also after another property is added', async () => {
    const user = userEvent.setup()
    await openProperties(user)
    await pick(user, 'Show in Address List')
    await chooseShowInAddressList(user, 'No')
    await pick(user, 'Job Title')
    await confirm(user)

    expect(screen.getByText('No')).toBeInTheDocument()
    expect(await submitted(user)).toMatchObject({
      id: 'user-1',
      showInAddressList: false,
    })
  })

  it('still shows and sends the property after Back, also when another is added', async () => {
    const user = userEvent.setup()
    await openProperties(user)
    await pick(user, 'Show in Address List')
    await chooseShowInAddressList(user, 'No')
    await confirm(user)
    await user.click(screen.getByRole('button', { name: 'Back' }))

    expect(
      screen.getByRole('combobox', { name: 'Show in Address List' })
    ).toHaveTextContent('No')

    await pick(user, 'Job Title')
    await confirm(user)
    expect(await submitted(user)).toMatchObject({ showInAddressList: false })
  })

  it('confirms an untouched property as Not set and sends nothing for it', async () => {
    const user = userEvent.setup()
    await openProperties(user)
    await pick(user, 'Show in Address List')
    await confirm(user)

    expect(screen.getByText('Not set')).toBeInTheDocument()
    expect(await submitted(user)).toEqual({
      id: 'user-1',
      tenantFilter: 'contoso.com',
    })
  })
})
