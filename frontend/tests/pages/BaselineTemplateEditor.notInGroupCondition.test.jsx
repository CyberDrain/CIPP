import React from 'react'
import { describe, it, expect, vi } from 'vitest'
import { screen, waitFor, within } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { renderWithProviders } from '../test-utils'
import router from '../mocks/next-router'
import fixture from '../mocks/baseline-tenant-fixture.json'

vi.mock('../../src/api/ApiCall', async () =>
  (await import('../mocks/api-call')).apiCallMock()
)
import { api, getResult, postResult } from '../mocks/api-call'

import Page from '../../src/pages/tenant/baselines/template.jsx'

const condition = {
  type: 'notInGroup',
  group: 'g-optout',
  groupName: 'MFA opt-out',
}
const baseline = {
  ...fixture.baseline,
  stages: [
    ...fixture.baseline.stages,
    {
      name: 'MFA',
      logic: 'and',
      conditions: [condition],
      standards: [],
      standardsConfig: [],
    },
  ],
}

const baselinesResult = getResult({ data: [baseline] })
const definitionsResult = getResult({ data: fixture.definitions })
const customVariablesResult = getResult({ data: { Results: [] } })
// The group list never loads: the picker must still show the stored group name.
const emptyResult = getResult({ isSuccess: false })
const posted = []
api.get = (opts) => {
  if (opts?.url === '/api/ListBaselines') return baselinesResult
  if (opts?.url === '/api/ListBaselineStandards') return definitionsResult
  if (opts?.url?.startsWith('/api/ListCustomVariables'))
    return customVariablesResult
  return emptyResult
}
api.post = () => postResult({ mutate: (request) => posted.push(request) })
router.query = { id: fixture.baseline.GUID }
router.pathname = '/tenant/baselines/template'

describe('Baseline template editor - "Is not in tenant group" condition', () => {
  it('prefills a stored condition with its group picker and saves it back unchanged', async () => {
    const user = userEvent.setup()
    renderWithProviders(<Page />)
    await user.click(await screen.findByRole('tab', { name: 'Stage 2: MFA' }))

    expect(screen.getByRole('combobox', { name: 'Condition' })).toHaveValue(
      'Is not in tenant group'
    )
    expect(screen.getByRole('combobox', { name: 'Tenant group' })).toHaveValue(
      'MFA opt-out'
    )

    await user.click(screen.getByRole('button', { name: /Save Baseline/ }))
    const dialog = (await screen.findByText(/Save this baseline\?/)).closest(
      '[role="dialog"]'
    )
    await user.click(within(dialog).getByRole('button', { name: 'Confirm' }))

    await waitFor(() => expect(posted).toHaveLength(1))
    expect(posted[0].data.stages[1].conditions).toEqual([
      expect.objectContaining(condition),
    ])
  }, 30000)
})
