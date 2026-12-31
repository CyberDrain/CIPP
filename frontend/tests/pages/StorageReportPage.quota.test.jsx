import { screen, waitFor, within } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { useState } from 'react'
import { beforeEach, describe, expect, it, vi } from 'vitest'
import { renderWithProviders, settingsWith } from '../test-utils'

const captured = vi.hoisted(() => ({ tables: {} }))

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
vi.mock('../../src/components/CippTable/CippDataTable', () => ({
  CippDataTable: (props) => {
    captured.tables[props.title] = props
    return null
  },
}))
vi.mock('../../src/components/CippCards/CippChartCard', () => ({
  CippChartCard: () => null,
}))
vi.mock('../../src/components/CippCards/CippSharePointQuotaCard', () => ({
  CippSharePointQuotaCard: () => null,
}))
vi.mock('../../src/components/CippComponents/CippStorageCleanupDrawer', () => ({
  CippStorageCleanupDrawer: () => null,
}))
vi.mock('../../src/components/CippPdf/StorageReportButton', () => ({
  StorageReportButton: () => null,
}))

import axios from 'axios'
import { CippApiDialog } from '../../src/components/CippComponents/CippApiDialog'
import Page from '../../src/pages/teams-share/reports/storage-report/index.jsx'

const site = (name, storageAllocatedInGigabytes) => ({
  displayName: name,
  webUrl: `https://contoso.sharepoint.com/sites/${name}`,
  storageAllocatedInGigabytes,
})
const alpha = site('Alpha', 10)
const bravo = site('Bravo', 20)

const Host = ({ table, row }) => {
  const [action, setAction] = useState(null)
  return (
    <>
      <Page />
      <button
        onClick={() =>
          setAction(
            captured.tables[table].actions.find((a) => a.label === 'Set quota…')
          )
        }
      >
        open
      </button>
      {action && (
        <CippApiDialog
          createDialog={{ open: true, handleClose: () => {} }}
          title="Set quota"
          api={action}
          row={row}
          fields={action.fields}
          defaultvalues={action.defaultvalues}
          relatedQueryKeys={[]}
        />
      )}
    </>
  )
}

const setWarningLevel = async (table, row) => {
  const user = userEvent.setup()
  renderWithProviders(<Host table={table} row={row} />, {
    settings: settingsWith({ currentTenant: 'contoso.com' }),
  })
  if (table === 'OneDrive Accounts')
    await user.click(screen.getByRole('tab', { name: /^OneDrive/ }))
  await user.click(screen.getByText('open'))
  const dialog = within(await screen.findByRole('dialog'))
  const warning = dialog.getByRole('spinbutton', {
    name: 'Storage warning level (MB)',
  })
  await user.clear(warning)
  await user.type(warning, '5000')
  await user.click(dialog.getByRole('button', { name: 'Confirm' }))
  await waitFor(() =>
    expect(axios.post).toHaveBeenCalledTimes([row].flat().length)
  )
  return axios.post.mock.calls.map(([, body]) => body)
}

beforeEach(() => {
  captured.tables = {}
  axios.get.mockReset().mockResolvedValue({ data: [] })
  axios.post.mockReset().mockResolvedValue({ data: { Results: 'ok' } })
})

describe.each(['SharePoint Sites', 'OneDrive Accounts'])(
  'Set quota on %s',
  (table) => {
    it('leaves the storage limit of several selected rows alone when only the warning is set', async () => {
      const sent = await setWarningLevel(table, [alpha, bravo])
      expect(sent.map((body) => body.SiteUrl)).toEqual([
        alpha.webUrl,
        bravo.webUrl,
      ])
      for (const body of sent) {
        expect(body.StorageWarningLevel).toBe(5000)
        expect(body).not.toHaveProperty('StorageMaximumLevel')
      }
    })

    it('keeps Confirm off until a limit or warning level is entered for several rows', async () => {
      const user = userEvent.setup()
      renderWithProviders(<Host table={table} row={[alpha, bravo]} />, {
        settings: settingsWith({ currentTenant: 'contoso.com' }),
      })
      if (table === 'OneDrive Accounts')
        await user.click(screen.getByRole('tab', { name: /^OneDrive/ }))
      await user.click(screen.getByText('open'))
      const dialog = within(await screen.findByRole('dialog'))
      const confirm = dialog.getByRole('button', { name: 'Confirm' })
      await waitFor(() => expect(confirm).toBeDisabled())
      await user.type(
        dialog.getByRole('spinbutton', { name: 'Storage warning level (MB)' }),
        '5000'
      )
      await waitFor(() => expect(confirm).toBeEnabled())
    })

    it('still prefills the limit of a single row', async () => {
      const [body] = await setWarningLevel(table, bravo)
      expect(body.StorageMaximumLevel).toBe(20480)
    })
  }
)
