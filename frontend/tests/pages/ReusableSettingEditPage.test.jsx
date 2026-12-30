import React from 'react'
import { describe, it, expect, vi } from 'vitest'
import { screen, waitFor } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { renderWithProviders } from '../test-utils'
import router from '../mocks/next-router'

vi.mock('../../src/api/ApiCall', async () =>
  (await import('../mocks/api-call')).apiCallMock()
)
import { ApiGetCall, ApiPostCall } from '../../src/api/ApiCall'
import { api, getResult, postResult } from '../mocks/api-call'

vi.mock('../../src/components/CippFormPages/CippJSONView', () => ({ default: () => null }))

import EditReusableSetting from '../../src/pages/endpoint/MEM/reusable-settings/edit.jsx'

const rawJSON = '{"id":"setting-1","settingInstance":{}}'

describe('Edit reusable setting page', () => {
  // without an ID the endpoint returns every setting, and the page would edit the first one
  it('does not load a setting when the link has no ID', () => {
    router.query = { tenant: 'contoso.com' }
    api.get = getResult({ data: undefined })
    api.post = postResult({ isIdle: true })
    renderWithProviders(<EditReusableSetting />)

    expect(ApiGetCall).toHaveBeenCalledWith(
      expect.objectContaining({ url: '/api/ListIntuneReusableSettings', waiting: false })
    )
  }, 30000)

  it('sends the edit to the tenant setting, not to the template deploy', async () => {
    router.query = { id: 'setting-1', tenant: 'contoso.com' }
    api.get = getResult({
      data: [{ id: 'setting-1', displayName: 'Sites', description: 'old', RawJSON: rawJSON }],
    })
    api.post = postResult({ isIdle: true })
    const user = userEvent.setup()
    renderWithProviders(<EditReusableSetting />)

    const description = await screen.findByRole('textbox', { name: 'Description' })
    await user.clear(description)
    await user.type(description, 'new')
    await user.click(screen.getByRole('button', { name: 'Submit' }))

    await waitFor(() => expect(api.post.mutate).toHaveBeenCalled())
    expect(api.post.mutate.mock.calls[0][0]).toMatchObject({
      url: '/api/EditIntuneReusableSetting',
      data: {
        tenantFilter: 'contoso.com',
        ID: 'setting-1',
        displayName: 'Sites',
        description: 'new',
        rawJSON,
      },
    })
    // the list and this record are cached under keys that both start with this name
    expect(ApiPostCall).toHaveBeenCalledWith(
      expect.objectContaining({ relatedQueryKeys: 'ListIntuneReusableSettings*' })
    )
  }, 30000)
})
