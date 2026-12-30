import { renderWithProviders } from '../test-utils'
import { resolveActionLink } from '../../src/components/CippTable/util-row-open'

const tableProps = vi.hoisted(() => ({ current: null }))
vi.mock('../../src/layouts/index', () => ({ Layout: vi.fn() }))
vi.mock('../../src/layouts/TabbedLayout', () => ({ TabbedLayout: vi.fn() }))
vi.mock('../../src/components/CippComponents/CippTablePage.jsx', () => ({
  CippTablePage: (props) => {
    tableProps.current = props
    return null
  },
}))

import Page from '../../src/pages/security/safelinks/safelinks/index'

const action = (label) => {
  renderWithProviders(<Page />)
  return tableProps.current.actions.find((item) => item.label === label)
}

describe('Safe Links policies page - actions', () => {
  // EditSafeLinksPolicy reads RuleName, State and Priority and ignores everything else
  it.each([
    ['Enable Rule', { PolicyName: 'PolicyName', RuleName: 'RuleName', State: true }],
    ['Disable Rule', { PolicyName: 'PolicyName', RuleName: 'RuleName', State: false }],
    ['Set Priority', { PolicyName: 'PolicyName', RuleName: 'RuleName' }],
  ])('%s sends the fields the endpoint reads', (label, data) => {
    expect(action(label).data).toEqual(data)
  })

  it('opens the edit page from a row, which carries no tenant of its own', () => {
    const row = { PolicyName: 'Sales', RuleName: 'Sales_Rule' }
    expect(
      resolveActionLink(action('Edit Safe Links Policy'), row, { currentTenant: 'contoso.com' })
    ).toBe('/security/safelinks/safelinks/edit?PolicyName=Sales&RuleName=Sales_Rule')
  })
})
