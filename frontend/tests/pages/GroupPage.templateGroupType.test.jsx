import React from 'react'
import { describe, it, expect, vi } from 'vitest'
import { renderWithProviders } from '../test-utils'
import router from '../mocks/next-router'
import { api, getResult } from '../mocks/api-call'

const captured = vi.hoisted(() => ({ row: null, actions: null }))
vi.mock('../../src/api/ApiCall', async () => (await import('../mocks/api-call')).apiCallMock())
vi.mock('../../src/layouts/HeaderedTabbedLayout', () => ({
  HeaderedTabbedLayout: ({ actions, actionsData }) => {
    captured.actions = actions
    captured.row = actionsData
    return null
  },
}))

import ViewPage from '../../src/pages/identity/administration/groups/group/index.jsx'

describe('group page: type sent to "Create template based on group"', () => {
  // AddGroupTemplate reads "security" as mail-enabled security, so a plain one has to say "generic"
  it.each([
    ['plain security', { mailEnabled: false, securityEnabled: true, groupTypes: [] }, 'generic'],
    ['mail-enabled security', { mailEnabled: true, securityEnabled: true, groupTypes: [] }, 'mailenabledsecurity'],
  ])('%s group', (_, flags, expected) => {
    captured.row = null
    router.query = { groupId: 'group-1' }
    const result = getResult({ data: { Results: [{ id: 'group-1', displayName: 'G', ...flags }] } })
    api.get = () => result
    renderWithProviders(<ViewPage />)
    const action = captured.actions.find((a) => a.label === 'Create template based on group')
    expect(captured.row[action.data.groupType]).toBe(expected)
  })
})
