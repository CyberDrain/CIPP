import React from 'react'
import { describe, it, expect, vi } from 'vitest'
import { renderWithProviders } from '../test-utils'
import router from '../mocks/next-router'
import { resolveRowTemplates } from '../../src/utils/resolve-row-templates'

vi.mock('../../src/api/ApiCall', async () => (await import('../mocks/api-call')).apiCallMock())
import { api, getResult, postResult } from '../mocks/api-call'

// Capture the member-of table the page builds, the cards themselves are not under test
const cards = vi.hoisted(() => ({ items: [] }))
vi.mock('../../src/components/CippCards/CippBannerListCard', () => ({
  CippBannerListCard: ({ items }) => {
    cards.items.push(...(items ?? []))
    return null
  },
}))
vi.mock('../../src/layouts/HeaderedTabbedLayout', () => ({
  HeaderedTabbedLayout: ({ children }) => <div>{children}</div>,
}))
vi.mock('../../src/components/CippComponents/CippUserSwitcher', () => ({ CippUserSwitcher: () => null }))
vi.mock('../../src/components/CippComponents/CippUserActions', () => ({ useCippUserActions: () => [] }))
vi.mock('../../src/components/CippComponents/CippRoleAssignmentActions', () => ({
  useCippRoleAssignmentActions: () => [],
}))

import UserPage from '../../src/pages/identity/administration/users/user/index.jsx'
import GroupPage from '../../src/pages/identity/administration/groups/group/index.jsx'
import DevicePage from '../../src/pages/endpoint/MEM/devices/device/index.jsx'

// memberOf rows as Graph returns them: no groupType or calculatedGroupType
const memberOf = [
  ['m365', ['Unified'], true, false],
  ['m365-security', ['Unified'], true, true],
  ['dl', [], true, false],
  ['mesg', [], true, true],
  ['security', [], false, true],
  ['dynamic', ['DynamicMembership'], false, true],
].map(([id, groupTypes, mailEnabled, securityEnabled]) => ({
  '@odata.type': '#microsoft.graph.group',
  id,
  displayName: id,
  groupTypes,
  mailEnabled,
  securityEnabled,
}))

describe('Edit Group from a member-of table', () => {
  it.each([
    ['user', UserPage, { userId: 'x1' }, 'userMemberOf'],
    ['group', GroupPage, { groupId: 'x1' }, 'groupMemberOf'],
    ['device', DevicePage, { deviceId: 'x1' }, 'deviceMemberOf'],
  ])('passes the type the edit page matches on (%s page)', (_, Page, query, bulkId) => {
    cards.items = []
    router.query = query
    const entity = { id: 'x1', displayName: 'X', deviceName: 'X', azureADDeviceId: 'a1' }
    const list = getResult({ data: [entity] })
    const wrapped = getResult({ data: { Results: [entity] } })
    api.get = (opts) => (opts?.data?.Endpoint ? wrapped : list)
    api.post = postResult({
      isSuccess: true,
      data: { data: [{ id: bulkId, status: 200, body: { value: memberOf } }] },
    })
    renderWithProviders(<Page />)

    const { table } = cards.items.find((item) => item.table?.title === 'Group Memberships')
    const { link } = table.actions.find((action) => action.label === 'Edit Group')
    const types = table.data.map((row) =>
      new URL(resolveRowTemplates(link, row), 'http://x').searchParams.get('groupType')
    )
    expect(types).toEqual([
      'Microsoft 365',
      'Microsoft 365',
      'Distribution List',
      'Mail-Enabled Security',
      'Security',
      'Security',
    ])
  })
})
