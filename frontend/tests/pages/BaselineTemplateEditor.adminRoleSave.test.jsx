import React from 'react'
import { it, expect, vi } from 'vitest'
import { screen, waitFor } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { renderWithProviders } from '../test-utils'
import router from '../mocks/next-router'
import fixture from '../mocks/baseline-tenant-fixture.json'

vi.mock('../../src/api/ApiCall', async () =>
  (await import('../mocks/api-call')).apiCallMock()
)
import { api, getResult, postResult } from '../mocks/api-call'

import Page from '../../src/pages/tenant/baselines/template.jsx'

const role = {
  label: 'Global Administrator',
  value: '62e90394-69f5-4237-9190-012177145e10',
}

// The alignment page titles the standard by the saved label, a bare id would show there instead.
it('saves the name of an admin role next to its id', async () => {
  const definitions = getResult({
    data: [
      {
        name: 'AdminRoleLimit',
        label: 'Limit',
        cat: 'Entra (AAD) Standards',
        impact: 'Low Impact',
        multiple: true,
        instanceIdentity: 'role',
        variables: { role: { type: 'AdminRoleSelect', label: 'Admin role' } },
      },
    ],
  })
  const baselines = getResult({
    data: [
      {
        ...fixture.baseline,
        stages: [
          {
            name: 'Stage 1',
            standards: ['AdminRoleLimit#1'],
            standardsConfig: [
              {
                standard: 'AdminRoleLimit',
                instance: 'AdminRoleLimit#1',
                variables: { role: { ...role, rawData: {} } },
              },
            ],
          },
        ],
      },
    ],
  })
  const empty = getResult({ isSuccess: false })
  api.get = (opts) =>
    ({
      '/api/ListBaselines': baselines,
      '/api/ListBaselineStandards': definitions,
    })[opts?.url] ?? empty
  const post = postResult()
  api.post = () => post
  router.query = { id: fixture.baseline.GUID }
  router.pathname = '/tenant/baselines/template'
  const user = userEvent.setup()
  renderWithProviders(<Page />)
  await screen.findByText(/Limit - Global Administrator/)

  await user.click(screen.getByRole('button', { name: /Save Baseline/ }))
  await user.click(await screen.findByRole('button', { name: 'Confirm' }))

  await waitFor(() => expect(post.mutate).toHaveBeenCalled())
  const { data } = post.mutate.mock.calls[0][0]
  expect(data.stages[0].standards[0].variables.role).toEqual(role)
}, 30000)
