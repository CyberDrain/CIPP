import React from 'react'
import { describe, it, expect, vi } from 'vitest'
import { screen, waitFor } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { renderWithProviders } from '../test-utils'
import router from '../mocks/next-router'
import { api, getResult, paginatedResult, postResult } from '../mocks/api-call'
import { CippApiDialog } from '../../src/components/CippComponents/CippApiDialog'

// Capture the actions each page defines so the real dialog runs the real definition
const captured = vi.hoisted(() => ({ actions: null, row: null }))
vi.mock('../../src/api/ApiCall', async () => (await import('../mocks/api-call')).apiCallMock())
vi.mock('../../src/components/CippComponents/CippTablePage.jsx', () => ({
  CippTablePage: ({ actions }) => {
    captured.actions = actions
    return null
  },
}))
vi.mock('../../src/layouts/HeaderedTabbedLayout', () => ({
  HeaderedTabbedLayout: ({ actions, actionsData }) => {
    captured.actions = actions
    captured.row = actionsData
    return null
  },
}))

import { ApiPostCall } from '../../src/api/ApiCall'
import AddTemplatePage from '../../src/pages/identity/administration/group-templates/add.jsx'
import ListPage from '../../src/pages/identity/administration/groups/index.jsx'
import ViewPage from '../../src/pages/identity/administration/groups/group/index.jsx'

// Graph group object, no allowExternal. ListGroups rows add calculatedGroupType, the view page
// computes its own
const group = {
  id: 'group-1',
  displayName: 'Sales DL',
  description: 'Sales',
  membershipRule: null,
  mailNickname: 'sales',
  mailEnabled: true,
  securityEnabled: false,
  groupTypes: [],
}

describe('Create template based on group', () => {
  it.each([
    ['list', ListPage, 'distributionList'],
    ['view', ViewPage, 'distribution'],
  ])('does not claim external senders are allowed (%s page)', async (_, Page, groupType) => {
    captured.row = null
    router.query = { groupId: 'group-1' }
    const result = getResult({ data: { Results: [group] } })
    api.get = () => result
    const post = postResult()
    api.post = () => post
    const { unmount } = renderWithProviders(<Page />)
    const action = captured.actions.find((a) => a.label === 'Create template based on group')
    unmount()
    post.mutate.mockClear()

    renderWithProviders(
      <CippApiDialog
        createDialog={{ open: true, handleClose: vi.fn() }}
        title="Create template"
        api={action}
        row={captured.row ?? { ...group, calculatedGroupType: 'distributionList' }}
      />
    )
    await userEvent.click(screen.getByRole('button', { name: 'Confirm' }))

    await waitFor(() => expect(post.mutate).toHaveBeenCalledTimes(1))
    const { data } = post.mutate.mock.calls[0][0]
    expect(data).toMatchObject({
      displayName: 'Sales DL',
      groupType,
      membershipRules: null,
      username: 'sales',
    })
    // Any non-empty string is truthy in New-CIPPGroup and would open the group to outsiders
    expect(data).not.toHaveProperty('allowExternal')
    expect([action.relatedQueryKeys].flat()).toContain('ListGroupTemplates')
  })
})

it('reloads the template list after a template is added', () => {
  router.query = {}
  const [get, post, list] = [getResult(), postResult(), paginatedResult()]
  api.get = () => get
  api.post = () => post
  api.paginated = () => list
  renderWithProviders(<AddTemplatePage />)

  // The key the Group Templates table and the deploy drawer read from
  expect(ApiPostCall.mock.calls.flatMap(([opts]) => opts.relatedQueryKeys)).toContain(
    'ListGroupTemplates'
  )
})
