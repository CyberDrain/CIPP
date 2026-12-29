import React from 'react'
import { describe, it, expect, vi } from 'vitest'
import { screen, waitFor } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { renderWithProviders } from '../test-utils'
import router from '../mocks/next-router'
import { api, getResult, paginatedResult, postResult } from '../mocks/api-call'

vi.mock('../../src/api/ApiCall', async () =>
  (await import('../mocks/api-call')).apiCallMock()
)

import Page from '../../src/pages/identity/administration/group-templates/edit.jsx'

const template = getResult({
  data: [
    {
      GUID: 'template-1',
      displayName: 'Sales',
      username: 'sales',
      groupType: 'm365',
      subscribeMembers: true,
    },
  ],
})
const emptyList = paginatedResult([])

describe('Edit Group Template page', () => {
  it('keeps "Subscribe members" on when another field is edited', async () => {
    router.query = { id: 'template-1' }
    api.get = () => template
    api.paginated = () => emptyList
    const post = postResult()
    api.post = () => post
    renderWithProviders(<Page />)

    expect(
      await screen.findByRole('switch', { name: /Subscribe members/ })
    ).toBeChecked()
    await userEvent.type(
      screen.getByRole('textbox', { name: /Description/ }),
      'x'
    )
    await userEvent.click(screen.getByRole('button', { name: 'Submit' }))

    await waitFor(() => expect(post.mutate).toHaveBeenCalledTimes(1))
    expect(post.mutate.mock.calls[0][0].data).toMatchObject({
      GUID: 'template-1',
      description: 'x',
      subscribeMembers: true,
    })
  })
})
