import { beforeEach, describe, expect, it, vi } from 'vitest'
import { renderWithProviders, settingsWith } from '../test-utils'
import { api, getResult, paginatedResult, postResult } from '../mocks/api-call'

const page = vi.hoisted(() => ({ props: null }))

vi.mock('../../src/api/ApiCall', async () =>
  (await import('../mocks/api-call')).apiCallMock()
)
vi.mock('../../src/layouts/index', () => ({ Layout: vi.fn() }))
vi.mock('../../src/layouts/TabbedLayout', () => ({ TabbedLayout: vi.fn() }))
vi.mock('../../src/components/CippCards/CippSharePointQuotaCard', () => ({
  CippSharePointQuotaCard: () => null,
}))
vi.mock('../../src/components/CippComponents/CippTablePage.jsx', () => ({
  CippTablePage: (props) => {
    page.props = props
    return null
  },
}))

import Page from '../../src/pages/teams-share/sharepoint/index.jsx'

const memberRequest = (currentTenant, row) => {
  renderWithProviders(<Page />, { settings: settingsWith({ currentTenant }) })
  return page.props.offCanvas.children(row).props.api.data
}

beforeEach(() => {
  api.get = getResult({ data: undefined })
  api.paginated = paginatedResult()
  api.post = postResult()
})

describe('SharePoint site members drawer', () => {
  const row = { siteId: 's1', webUrl: 'https://contoso.sharepoint.com/sites/a' }

  it.each(['AllTenants', 'group:g1'])(
    'asks the tenant of the site for its members under %s',
    (selection) => {
      const data = memberRequest(selection, { ...row, Tenant: 'contoso.com' })
      expect(data.tenantFilter).toBe('contoso.com')
      expect(data).not.toHaveProperty('tenantGroup')
    }
  )

  it('uses the selected tenant for live rows, which carry no tenant', () => {
    expect(memberRequest('fabrikam.com', row).tenantFilter).toBe('fabrikam.com')
  })
})
