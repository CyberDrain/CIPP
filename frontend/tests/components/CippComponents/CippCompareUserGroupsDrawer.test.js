import { describe, expect, it } from 'vitest'
import { buildGroupComparison } from '../../../src/components/CippComponents/CippCompareUserGroupsDrawer'

// Rows as Invoke-ListUserGroups returns them
const group = (id, DisplayName) => ({
  id,
  DisplayName,
  MailEnabled: false,
  Mail: null,
  SecurityGroup: true,
  GroupTypes: '',
  OnPremisesSync: null,
  IsAssignableToRole: null,
  calculatedGroupType: 'generic',
  groupType: 'Security',
})
const sales = group('g-sales', 'Sales')
const allStaff = group('g-all', 'All Staff')
const finance = group('g-fin', 'Finance')
const users = [
  { label: 'Adele Vance', value: 'u-adele' },
  { label: 'Alex Wilber', value: 'u-alex' },
]
const failure = {
  Results: [{ resultText: 'Request not found', state: 'error' }],
}

const cellsByGroup = (comparison) =>
  Object.fromEntries(comparison.rows.map((row) => [row.group.id, row.cells]))

describe('buildGroupComparison', () => {
  it('marks other users missing a reference group red and the reference missing a group yellow', () => {
    const comparison = buildGroupComparison(
      users,
      [
        [allStaff, sales],
        [allStaff, finance],
      ],
      'u-adele'
    )
    expect(cellsByGroup(comparison)).toEqual({
      'g-all': ['member', 'member'],
      'g-sales': ['member', 'missing'],
      'g-fin': ['notOnReference', 'member'],
    })
  })

  it('leaves a user unmarked when neither they nor the reference is in the group', () => {
    const comparison = buildGroupComparison(
      [...users, { label: 'Megan Bowen', value: 'u-megan' }],
      [[allStaff], [allStaff, finance], [allStaff]],
      'u-adele'
    )
    expect(cellsByGroup(comparison)['g-fin']).toEqual([
      'notOnReference',
      'member',
      'none',
    ])
  })

  it('adds every non-member, the reference included, but no user whose lookup failed', () => {
    const megan = { label: 'Megan Bowen', value: 'u-megan' }
    const comparison = buildGroupComparison(
      [...users, megan],
      [[], [finance], failure],
      'u-adele'
    )
    expect(comparison.rows[0]).toMatchObject({
      missing: [users[0]],
      addable: true,
    })
  })

  it('offers no add for dynamic or AD-synced groups', () => {
    const dynamic = {
      ...group('g-dyn', 'Dynamic'),
      GroupTypes: 'DynamicMembership',
    }
    const synced = { ...group('g-sync', 'Synced'), OnPremisesSync: true }
    const comparison = buildGroupComparison(
      users,
      [[dynamic, synced, sales], []],
      null
    )
    expect(comparison.rows.map((row) => [row.group.id, row.addable])).toEqual([
      ['g-dyn', false],
      ['g-sales', true],
      ['g-sync', false],
    ])
  })

  it('shows plain membership when no reference user is chosen', () => {
    const comparison = buildGroupComparison(users, [[sales], [finance]], null)
    expect(cellsByGroup(comparison)).toEqual({
      'g-sales': ['member', 'none'],
      'g-fin': ['none', 'member'],
    })
  })

  it('flags only groups some loaded user lacks as differences, sorted by name', () => {
    const comparison = buildGroupComparison(
      users,
      [[sales, allStaff], [allStaff]],
      null
    )
    expect(
      comparison.rows.map((row) => [row.group.DisplayName, row.same])
    ).toEqual([
      ['All Staff', true],
      ['Sales', false],
    ])
  })

  it('keeps a user whose lookup failed from making shared groups look different', () => {
    const comparison = buildGroupComparison(
      [...users, { label: 'Megan Bowen', value: 'u-megan' }],
      [[allStaff], [allStaff], failure],
      'u-megan'
    )
    expect(comparison.rows[0]).toMatchObject({
      cells: ['member', 'member', 'error'],
      same: true,
    })
    expect(comparison.counts).toEqual([1, 1, null])
  })
})
