import React from 'react'
import { describe, it, expect, vi, beforeEach } from 'vitest'
import { screen, waitFor } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { renderWithProviders } from '../test-utils'
import router from '../mocks/next-router'
import { api, getResult, paginatedResult, postResult } from '../mocks/api-call'

vi.mock('../../src/api/ApiCall', async () =>
  (await import('../mocks/api-call')).apiCallMock()
)

import Page from '../../src/pages/email/administration/contacts/edit.jsx'

const contact = getResult({
  data: {
    id: 'contact-1',
    displayName: 'Helpdesk',
    mail: 'helpdesk@example.com',
    website: 'https://old.example.com',
    mailTip: 'Old tip',
    addresses: [{ city: 'Aarhus', state: 'Old state' }],
  },
})
const emptyList = paginatedResult([])

describe('Edit Contact page', () => {
  let post
  beforeEach(() => {
    router.query = { id: 'contact-1' }
    api.get = () => contact
    api.paginated = () => emptyList
    post = postResult()
    api.post = () => post
  })

  const field = (name) => screen.getByRole('textbox', { name })
  const submit = async () => {
    await userEvent.click(screen.getByRole('button', { name: 'Submit' }))
    await waitFor(() => expect(post.mutate).toHaveBeenCalledTimes(1))
    return post.mutate.mock.calls[0][0].data
  }

  it('shows and saves State, Website and Mail Tip', async () => {
    renderWithProviders(<Page />)
    await waitFor(() => expect(field('State')).toHaveValue('Old state'))
    expect(field('Website')).toHaveValue('https://old.example.com')
    expect(field('Mail Tip')).toHaveValue('Old tip')

    await userEvent.clear(field('State'))
    await userEvent.type(field('State'), 'New state')

    expect(await submit()).toMatchObject({
      State: 'New state',
      website: 'https://old.example.com',
      mailTip: 'Old tip',
    })
  })

  it('sends cleared fields as null, so they are not dropped from the request', async () => {
    renderWithProviders(<Page />)
    await waitFor(() => expect(field('City')).toHaveValue('Aarhus'))
    for (const name of ['City', 'State', 'Website', 'Mail Tip'])
      await userEvent.clear(field(name))

    expect(await submit()).toMatchObject({
      City: null,
      State: null,
      website: null,
      mailTip: null,
    })
  })
})
