import React from 'react'
import { fireEvent, screen, waitFor, within } from '@testing-library/react'
import { useForm } from 'react-hook-form'
import { renderWithProviders } from '../../test-utils'
import CippAppPermissionBuilder from '../../../src/components/CippComponents/CippAppPermissionBuilder'

const { GRAPH, principals, api, onSubmit } = vi.hoisted(() => {
  const GRAPH = '00000003-0000-0000-c000-000000000000'
  const principal = (appId, displayName, roles) => ({
    id: `sp-${appId}`,
    appId,
    displayName,
    appRoles: roles.map((value) => ({
      id: `role-${value}`,
      value,
      description: value,
    })),
    publishedPermissionScopes: [],
  })
  return {
    GRAPH,
    onSubmit: vi.fn(),
    api: { listKey: null, createKeys: null, listFails: false },
    principals: [
      principal(GRAPH, 'Microsoft Graph', ['User.Read.All', 'Mail.Read']),
      principal('exchange', 'Exchange Online', ['Exchange.ManageAsApp']),
      principal('sharepoint', 'SharePoint Online', ['Sites.Read.All']),
    ],
  }
})

const results = {
  list: { Metadata: { Success: true }, Results: principals },
  byId: Object.fromEntries(principals.map((sp) => [sp.id, { Results: sp }])),
}

vi.mock('../../../src/api/ApiCall', () => {
  const idle = {
    isSuccess: false,
    isPending: false,
    isFetching: false,
    isError: false,
  }
  return {
    ApiGetCall: ({ url, queryKey }) => {
      const id = url?.split('?Id=')[1]
      if (url === '/api/ExecServicePrincipals') {
        api.listKey = queryKey
      }
      return {
        ...idle,
        isSuccess: Boolean(id) || !api.listFails,
        data: id ? results.byId[id] : results.list,
        refetch: vi.fn(),
      }
    },
    ApiPostCall: ({ relatedQueryKeys }) => {
      api.createKeys = relatedQueryKeys
      return { ...idle, mutate: vi.fn() }
    },
    ApiGetCallWithPagination: () => idle,
  }
})

// the table virtualizes to zero rows in jsdom, so list the values it is given
vi.mock('../../../src/components/CippTable/CippDataTable', () => ({
  CippDataTable: ({ title, data }) => (
    <ul aria-label={title}>
      {data.map((row) => (
        <li key={row.id}>{row.value}</li>
      ))}
    </ul>
  ),
}))

vi.mock('../../../src/components/CippComponents/CippFormComponent', () => ({
  default: ({ name, label, options, formControl }) => (
    <select
      aria-label={label}
      onChange={(event) =>
        formControl.setValue(
          name,
          options.find((option) => option.value === event.target.value)
        )
      }
    >
      <option value="">none</option>
      {options.map((option) => (
        <option key={option.value} value={option.value}>
          {option.label}
        </option>
      ))}
    </select>
  ),
}))

const Harness = ({ permissions }) => {
  const formControl = useForm({ defaultValues: { servicePrincipal: null } })
  const [currentPermissions] = React.useState({ Permissions: permissions })
  return (
    <CippAppPermissionBuilder
      formControl={formControl}
      currentPermissions={currentPermissions}
      onSubmit={onSubmit}
      updatePermissions={{ isPending: false }}
    />
  )
}

const none = { applicationPermissions: [], delegatedPermissions: [] }
const setup = (permissions = { [GRAPH]: none }) =>
  renderWithProviders(<Harness permissions={permissions} />)
const table = (name) =>
  screen.findByRole('list', { name: `${name} Application Permissions` })
const toggle = (name) =>
  fireEvent.click(
    screen.getByText(name, { selector: '.MuiAccordionSummary-root *' })
  )
const addRow = async (principal, permission) => {
  const panel = (await table(principal)).closest('[role="tabpanel"]')
  fireEvent.change(within(panel).getByLabelText('Application Permissions'), {
    target: { value: `role-${permission}` },
  })
  fireEvent.click(within(panel).getByLabelText('Add Permission'))
  await within(panel).findByText(permission, { selector: 'li' })
}
const saveChanges = () => screen.findByRole('button', { name: 'Save Changes' })
const pickPrincipal = (appId) =>
  fireEvent.change(
    screen.getByLabelText('Add a Service Principal (optional)'),
    {
      target: { value: appId },
    }
  )

describe('CippAppPermissionBuilder', () => {
  it('keeps unsaved rows when another service principal is picked and added', async () => {
    setup()
    await addRow('Microsoft Graph', 'User.Read.All')

    pickPrincipal('exchange')
    expect(
      within(await table('Microsoft Graph')).getByText('User.Read.All')
    ).toBeInTheDocument()

    fireEvent.click(screen.getByLabelText('Add Service Principal'))
    await screen.findByText('Exchange Online')
    expect(
      within(await table('Microsoft Graph')).getByText('User.Read.All')
    ).toBeInTheDocument()
  })

  it('keeps unsaved rows when another section is opened', async () => {
    setup({ [GRAPH]: none, exchange: none })
    toggle('Microsoft Graph')
    await addRow('Microsoft Graph', 'User.Read.All')

    toggle('Exchange Online')
    await table('Exchange Online')
    // reopening a section that is still closing would keep its rows in any case
    await waitFor(() =>
      expect(
        screen.queryByRole('list', {
          name: 'Microsoft Graph Application Permissions',
        })
      ).not.toBeInTheDocument()
    )
    toggle('Microsoft Graph')

    expect(
      within(await table('Microsoft Graph')).getByText('User.Read.All')
    ).toBeInTheDocument()
  })

  it('keeps unsaved rows when a section above it is removed', async () => {
    setup({ exchange: none, [GRAPH]: none, sharepoint: none })
    toggle('SharePoint Online')
    await addRow('SharePoint Online', 'Sites.Read.All')

    fireEvent.click(screen.getByLabelText('Remove Exchange Online'))
    await waitFor(() =>
      expect(screen.queryByText('Exchange Online')).not.toBeInTheDocument()
    )

    expect(
      within(await table('SharePoint Online')).getByText('Sites.Read.All')
    ).toBeInTheDocument()
  })

  it('keeps unsaved rows, and can still reset, when refreshing the service principal list fails', async () => {
    setup()
    await addRow('Microsoft Graph', 'User.Read.All')
    api.listFails = true
    pickPrincipal('exchange')
    expect(
      within(await table('Microsoft Graph')).getByText('User.Read.All')
    ).toBeInTheDocument()

    fireEvent.click(await saveChanges())
    fireEvent.click(screen.getByLabelText(/Reset to Current Defaults/))
    fireEvent.click(screen.getByRole('button', { name: 'Save' }))
    api.listFails = false
    expect(onSubmit).toHaveBeenLastCalledWith({
      Permissions: { [GRAPH]: none },
    })
  })

  it('warns that Save leaves out a section until its changes are saved', async () => {
    setup({ [GRAPH]: none, exchange: none })
    toggle('Microsoft Graph')
    await table('Microsoft Graph')
    expect(screen.queryByText(/Save leaves out/)).not.toBeInTheDocument()

    await addRow('Microsoft Graph', 'User.Read.All')
    expect(
      await screen.findByText(/Save leaves out the changes in Microsoft Graph/)
    ).toBeInTheDocument()

    fireEvent.click(await saveChanges())
    await waitFor(() =>
      expect(screen.queryByText(/Save leaves out/)).not.toBeInTheDocument()
    )
  })

  it('lets a new service principal be saved without permissions, and disables Save Changes once saved', async () => {
    setup({})
    pickPrincipal('exchange')
    fireEvent.click(screen.getByLabelText('Add Service Principal'))
    await screen.findByText('Exchange Online')
    toggle('Exchange Online')
    await table('Exchange Online')
    expect(await saveChanges()).toBeEnabled()
    fireEvent.click(await saveChanges())
    fireEvent.click(screen.getByRole('button', { name: 'Save' }))
    expect(onSubmit).toHaveBeenLastCalledWith({
      Permissions: { [GRAPH]: none, exchange: none },
    })

    toggle('Exchange Online')
    await waitFor(async () => expect(await saveChanges()).toBeDisabled())
    await addRow('Exchange Online', 'Exchange.ManageAsApp')
    fireEvent.click(await saveChanges())
    toggle('Exchange Online')
    await waitFor(async () => expect(await saveChanges()).toBeDisabled())
  })

  it('discards unsaved rows on reset', async () => {
    setup()
    await addRow('Microsoft Graph', 'User.Read.All')

    fireEvent.click(screen.getByLabelText(/Reset to Current Defaults/))

    await waitFor(async () =>
      expect(
        within(await table('Microsoft Graph')).queryByText('User.Read.All')
      ).not.toBeInTheDocument()
    )
    expect(screen.queryByText(/Save leaves out/)).not.toBeInTheDocument()
  })

  it('opens a service principal that is already listed instead of listing it twice', async () => {
    setup({ [GRAPH]: none, exchange: none })
    await screen.findByText('Exchange Online')
    expect(screen.queryByRole('list')).not.toBeInTheDocument()

    pickPrincipal(GRAPH)
    fireEvent.click(screen.getByLabelText('Add Service Principal'))
    expect(
      screen.getAllByText('Microsoft Graph', {
        selector: '.MuiAccordionSummary-root *',
      })
    ).toHaveLength(1)
    expect(await table('Microsoft Graph')).toBeInTheDocument()
  })

  it('shows the imported permissions instead of the unsaved rows after a manifest import', async () => {
    setup()
    await addRow('Microsoft Graph', 'User.Read.All')

    fireEvent.click(screen.getByLabelText('Import Manifest'))
    const manifest = {
      isFallbackPublicClient: true,
      signInAudience: 'AzureADMultipleOrgs',
      displayName: 'Contoso',
      web: {},
      requiredResourceAccess: [
        {
          resourceAppId: GRAPH,
          resourceAccess: [{ id: 'role-Mail.Read', type: 'Role' }],
        },
      ],
    }
    await waitFor(() =>
      expect(document.querySelector('input[type="file"]')).toBeTruthy()
    )
    fireEvent.change(document.querySelector('input[type="file"]'), {
      target: {
        files: [
          new File([JSON.stringify(manifest)], 'app.json', {
            type: 'application/json',
          }),
        ],
      },
    })
    fireEvent.click(await screen.findByRole('button', { name: 'Import' }))

    const rows = within(await table('Microsoft Graph'))
    expect(await rows.findByText('Mail.Read')).toBeInTheDocument()
    expect(rows.queryByText('User.Read.All')).not.toBeInTheDocument()
  })

  it('refreshes the service principal list after creating one', async () => {
    setup()
    await table('Microsoft Graph')
    expect(api.createKeys).toContain(api.listKey)
  })
})
