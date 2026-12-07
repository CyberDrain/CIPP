import { render, screen, act } from '@testing-library/react'
import { describe, it, expect, vi, beforeEach } from 'vitest'

let searchParams = new URLSearchParams()
let currentTenant = 'AllTenants'

vi.mock('next/navigation', () => ({
  usePathname: () => '/tenant/conditional/list-policies',
  useSearchParams: () => searchParams,
}))
vi.mock('react-redux', () => ({ useDispatch: () => vi.fn() }))
vi.mock('../../src/hooks/use-settings', () => ({
  useSettings: () => ({ currentTenant, handleUpdate: vi.fn() }),
}))
vi.mock('../../src/hooks/use-breakpoint', () => ({
  useIsMobileLayout: () => false,
}))
vi.mock('../../src/api/ApiCall', () => ({
  ApiGetCall: ({ queryKey }) => {
    if (queryKey === 'TenantSelector') {
      return {
        isSuccess: true,
        isError: false,
        data: [
          { defaultDomainName: 'AllTenants', customerId: 'AllTenants' },
          { defaultDomainName: 'contoso.com', customerId: 'c1' },
        ],
      }
    }
    return {
      isSuccess: false,
      isError: false,
      isFetching: false,
      data: undefined,
    }
  },
}))
const Empty = () => null
vi.mock('../../src/layouts/footer', () => ({ Footer: Empty }))
vi.mock('../../src/layouts/mobile-nav', () => ({ MobileNav: Empty }))
vi.mock('../../src/layouts/side-nav', () => ({ SideNav: Empty }))
vi.mock('../../src/layouts/top-nav', () => ({ TopNav: Empty }))
vi.mock('../../src/components/CippComponents/CippBreadcrumbNav', () => ({
  CippBreadcrumbNav: Empty,
}))
vi.mock('../../src/components/CippComponents/SsoMigrationDialog', () => ({
  SsoMigrationDialog: Empty,
}))
vi.mock('../../src/components/CippComponents/ForcedSsoMigrationDialog', () => ({
  ForcedSsoMigrationDialog: Empty,
}))
vi.mock('../../src/components/CippComponents/SubscriptionEndedDialog', () => ({
  SubscriptionEndedDialog: Empty,
}))
vi.mock('../../src/components/CippComponents/FailedPaymentDialog', () => ({
  FailedPaymentDialog: Empty,
}))
vi.mock(
  '../../src/components/CippComponents/LegacyInfrastructureDialog',
  () => ({
    LegacyInfrastructureDialog: Empty,
  })
)
vi.mock('../../src/components/CippComponents/CippMaintenanceBanner', () => ({
  CippMaintenanceBanner: Empty,
}))
vi.mock('../../src/components/CippComponents/CippImpersonationBanner', () => ({
  CippImpersonationBanner: Empty,
}))

const { Layout } = await import('../../src/layouts/index')

const renderLayout = () =>
  render(
    <Layout tenantGroupSupport>
      <p>page content</p>
    </Layout>
  )

describe('Layout URL tenant gate', () => {
  beforeEach(() => {
    searchParams = new URLSearchParams()
    currentTenant = 'AllTenants'
  })

  it('keeps the page mounted when a row action scopes the selection to its tenant', () => {
    searchParams = new URLSearchParams('tenantFilter=AllTenants')
    const view = renderLayout()
    expect(screen.getByText('page content')).toBeInTheDocument()

    currentTenant = 'contoso.com'
    act(() => {
      view.rerender(
        <Layout tenantGroupSupport>
          <p>page content</p>
        </Layout>
      )
    })
    expect(screen.getByText('page content')).toBeInTheDocument()
  })

  it('waits for a deep-linked URL tenant before rendering the page', () => {
    searchParams = new URLSearchParams('tenantFilter=contoso.com')
    renderLayout()
    expect(screen.queryByText('page content')).toBeNull()
  })

  it('waits again when the URL moves to another tenant', () => {
    searchParams = new URLSearchParams('tenantFilter=AllTenants')
    const view = renderLayout()
    expect(screen.getByText('page content')).toBeInTheDocument()

    searchParams = new URLSearchParams('tenantFilter=contoso.com')
    act(() => {
      view.rerender(
        <Layout tenantGroupSupport>
          <p>page content</p>
        </Layout>
      )
    })
    expect(screen.queryByText('page content')).toBeNull()
  })
})
