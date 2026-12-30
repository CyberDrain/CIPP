import { act, screen, waitFor, within } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { onlineManager, useQueryClient } from '@tanstack/react-query'
import { useState } from 'react'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { renderWithProviders, settingsWith } from '../test-utils'

const page = vi.hoisted(() => ({ props: null }))

vi.mock('axios', () => ({
  default: {
    get: vi.fn(),
    post: vi.fn(),
    interceptors: { request: { use: vi.fn() } },
  },
  isAxiosError: (error) => Boolean(error?.response),
}))
vi.mock('../../src/utils/cippVersion', () => ({
  buildVersionedHeaders: async () => ({}),
}))
vi.mock('../../src/hooks/use-permissions', () => ({
  usePermissions: () => ({ checkPermissions: () => true }),
}))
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

import axios from 'axios'
import { CippApiDialog } from '../../src/components/CippComponents/CippApiDialog'
import OneDrivePage from '../../src/pages/teams-share/onedrive/index.jsx'
import SharePointPage from '../../src/pages/teams-share/sharepoint/index.jsx'

// shape of Invoke-ListSiteProperties
const properties = (title, url) => ({
  Url: url,
  Title: title,
  Template: 'SITEPAGEPUBLISHING#0',
  SharingCapability: 'Disabled',
  DefaultSharingLinkType: 'None',
  DefaultLinkPermission: 'None',
  SharingDomainRestrictionMode: 'None',
  SharingAllowedDomainList: '',
  SharingBlockedDomainList: '',
  OverrideTenantAnonymousLinkExpirationPolicy: false,
  AnonymousLinkExpirationInDays: 0,
  LockState: 'Unlock',
  StorageMaximumLevel: 26214400,
  StorageWarningLevel: 0,
  StorageUsage: 0,
  InheritVersionPolicyFromTenant: true,
  EnableAutoExpirationVersionTrim: false,
  MajorVersionLimit: 0,
  ExpireVersionsAfterDays: 0,
})
const site = (name, rootWebTemplate = 'Communication site') => ({
  siteId: name,
  displayName: name,
  webUrl: `https://contoso.sharepoint.com/sites/${name}`,
  rootWebTemplate,
})
const alpha = site('Alpha')
const bravo = site('Bravo')
const team = site('Team', 'Group')

const pages = [
  ['SharePoint', SharePointPage, 'Edit Site'],
  ['OneDrive', OneDrivePage, 'Edit OneDrive Site'],
]

const Host = ({ Page, label, row }) => {
  const [action, setAction] = useState(null)
  const queryClient = useQueryClient()
  return (
    <>
      <Page />
      <button
        onClick={() =>
          setAction(page.props.actions.find((a) => a.label === label))
        }
      >
        open
      </button>
      <button onClick={() => queryClient.invalidateQueries()}>refetch</button>
      {action && (
        <CippApiDialog
          createDialog={{ open: true, handleClose: () => setAction(null) }}
          title={label}
          api={action}
          row={row}
          relatedQueryKeys={[]}
          allowResubmit={action.allowResubmit}
        >
          {action.children}
        </CippApiDialog>
      )}
    </>
  )
}

const openDialog = async (Page, label, row) => {
  const user = userEvent.setup()
  renderWithProviders(<Host Page={Page} label={label} row={row} />, {
    settings: settingsWith({ currentTenant: 'contoso.com' }),
  })
  await user.click(screen.getByText('open'))
  return { user, dialog: within(await screen.findByRole('dialog')) }
}

const loadsProperties = () =>
  axios.get.mockImplementation(async (url, { params }) => {
    if (url !== '/api/ListSiteProperties') return { data: [] }
    const name = params.SiteUrl.split('/').pop()
    return { data: { Results: properties(name, params.SiteUrl) } }
  })
const posted = () => axios.post.mock.calls.map(([, body]) => body)

beforeEach(() => {
  axios.get.mockReset()
  axios.post.mockReset()
  axios.post.mockResolvedValue({ data: { Results: 'ok' } })
})

afterEach(() => onlineManager.setOnline(true))

describe.each(pages)('Edit site on the %s page', (_, Page, label) => {
  it('leaves every site its own name when several are edited at once', async () => {
    loadsProperties()
    const { user, dialog } = await openDialog(Page, label, [alpha, bravo])
    const quota = await dialog.findByRole('spinbutton', {
      name: 'Storage Limit (MB)',
    })
    await user.clear(quota)
    await user.type(quota, '1000')
    await user.click(dialog.getByRole('button', { name: 'Confirm' }))

    await waitFor(() => expect(posted()).toHaveLength(2))
    expect(posted().map((body) => body.SiteUrl)).toEqual([
      alpha.webUrl,
      bravo.webUrl,
    ])
    for (const body of posted()) {
      expect(body).not.toHaveProperty('Title')
      expect(body.StorageMaximumLevel).toBe(1000)
    }
    expect(dialog.queryByRole('textbox', { name: 'Site Name' })).toBeNull()
  })

  // the row menu passes the row itself, bulk actions pass a one-row array
  it.each([
    ['the row menu', alpha],
    ['bulk actions with one row', [alpha]],
  ])('still renames a single site opened from %s', async (_source, row) => {
    loadsProperties()
    const { user, dialog } = await openDialog(Page, label, row)
    const name = await dialog.findByRole('textbox', { name: 'Site Name' })
    await waitFor(() => expect(name).toHaveValue('Alpha'))
    await user.clear(name)
    await user.type(name, 'Renamed')
    await user.click(dialog.getByRole('button', { name: 'Confirm' }))

    await waitFor(() => expect(posted()).toHaveLength(1))
    expect(posted()[0].Title).toBe('Renamed')
  })

  it('cannot be confirmed until the current values are in the form', async () => {
    let finish
    axios.get.mockImplementation((url) =>
      url === '/api/ListSiteProperties'
        ? new Promise((resolve) => (finish = resolve))
        : Promise.resolve({ data: [] })
    )
    const { user, dialog } = await openDialog(Page, label, alpha)
    await waitFor(() => expect(finish).toBeDefined())
    const confirm = dialog.getByRole('button', { name: 'Confirm' })
    await waitFor(() => expect(confirm).toBeDisabled())

    await act(async () =>
      finish({ data: { Results: properties('Alpha', alpha.webUrl) } })
    )
    await waitFor(() => expect(confirm).toBeEnabled())
    await user.click(confirm)
    await waitFor(() => expect(posted()).toHaveLength(1))
    expect(posted()[0].InheritVersionPolicyFromTenant).toBe(true)
  })

  // unchanged values keep their identity, so the form is not filled a second time
  it('can be confirmed again after a refetch returns the same values', async () => {
    loadsProperties()
    const { dialog } = await openDialog(Page, label, alpha)
    const confirm = dialog.getByRole('button', { name: 'Confirm' })
    await waitFor(() => expect(confirm).toBeEnabled())

    let finish
    axios.get.mockImplementation(() => new Promise((r) => (finish = r)))
    act(() => screen.getByText('refetch').click())
    await waitFor(() => expect(confirm).toBeDisabled())
    await act(async () =>
      finish({ data: { Results: properties('Alpha', alpha.webUrl) } })
    )
    await waitFor(() => expect(confirm).toBeEnabled())
  })

  // the request is paused, not running, and a confirmed edit would go out on reconnect
  it('cannot be confirmed while offline with nothing loaded', async () => {
    loadsProperties()
    onlineManager.setOnline(false)
    const { dialog } = await openDialog(Page, label, alpha)
    const confirm = dialog.getByRole('button', { name: 'Confirm' })
    await waitFor(() => expect(confirm).toBeDisabled())

    act(() => onlineManager.setOnline(true))
    await waitFor(() => expect(confirm).toBeEnabled())
  })

  it('cannot be confirmed when the current values failed to load', async () => {
    axios.get.mockImplementation(async (url) => {
      if (url !== '/api/ListSiteProperties') return { data: [] }
      throw Object.assign(new Error('failed'), {
        response: { status: 500, data: { Results: 'no access' } },
      })
    })
    const { dialog } = await openDialog(Page, label, alpha)
    await dialog.findByText(/Failed to load site properties/)
    expect(dialog.getByRole('button', { name: 'Confirm' })).toBeDisabled()
  })

  it('shows and sends what was saved when the same site is opened again', async () => {
    let sharing = 'ExternalUserSharingOnly'
    axios.get.mockImplementation(async (url, { params }) => ({
      data:
        url === '/api/ListSiteProperties'
          ? {
              Results: {
                ...properties('Alpha', params.SiteUrl),
                SharingCapability: sharing,
              },
            }
          : [],
    }))
    const { user, dialog } = await openDialog(Page, label, alpha)
    await waitFor(() =>
      expect(dialog.getByRole('button', { name: 'Confirm' })).toBeEnabled()
    )
    await user.click(dialog.getByRole('button', { name: 'Close' }))

    sharing = 'Disabled'
    await user.click(screen.getByText('open'))
    const reopened = within(await screen.findByRole('dialog'))
    const confirm = reopened.getByRole('button', { name: 'Confirm' })
    await waitFor(() => expect(confirm).toBeEnabled())
    await user.click(confirm)
    await waitFor(() => expect(posted()).toHaveLength(1))
    expect(posted()[0].SharingCapability).toBe('Disabled')
  })
})

describe('Bulk edit of a group-connected and another site', () => {
  const hiddenForGroupSites = [
    'SharingDomainRestrictionMode',
    'OverrideTenantAnonymousLinkExpirationPolicy',
    'InheritVersionPolicyFromTenant',
  ]
  // the first site decides which fields the dialog shows
  it.each([
    ['leaves out settings the dialog hides', [team, bravo], []],
    ['sends settings the dialog shows', [bravo, team], hiddenForGroupSites],
  ])('%s for the other site', async (_, rows, sent) => {
    loadsProperties()
    const { user, dialog } = await openDialog(SharePointPage, 'Edit Site', rows)
    const confirm = dialog.getByRole('button', { name: 'Confirm' })
    await waitFor(() => expect(confirm).toBeEnabled())
    await user.click(confirm)

    await waitFor(() => expect(posted()).toHaveLength(2))
    const sentTo = (site) => {
      const body = posted().find((b) => b.SiteUrl === site.webUrl)
      return hiddenForGroupSites.filter((key) => key in body)
    }
    expect(sentTo(bravo)).toEqual(sent)
    expect(sentTo(team)).toEqual([])
  })
})
