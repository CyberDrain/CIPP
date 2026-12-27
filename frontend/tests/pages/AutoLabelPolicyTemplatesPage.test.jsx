import React from 'react'
import { screen, waitFor, fireEvent } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { renderWithProviders, settingsWith } from '../test-utils'
import { api, getResult, postResult } from '../mocks/api-call'
import { ApiPostCall } from '../../src/api/ApiCall'
import { CippApiDialog } from '../../src/components/CippComponents/CippApiDialog'

const tableProps = vi.hoisted(() => ({ current: null }))
vi.mock('../../src/api/ApiCall', async () =>
  (await import('../mocks/api-call')).apiCallMock()
)
vi.mock('../../src/components/CippComponents/CippTablePage.jsx', () => ({
  CippTablePage: (props) => {
    tableProps.current = props
    return <div data-testid="table-page-stub">{props.cardButton}</div>
  },
}))
vi.mock('../../src/utils/permissions', () => ({
  PermissionButton: ({ requiredPermissions, children, onClick }) => (
    <button
      type="button"
      data-permissions={requiredPermissions.join(',')}
      onClick={onClick}
    >
      {children}
    </button>
  ),
}))

import Page from '../../src/pages/security/compliance/auto-label-policy-templates/index.jsx'

const template = {
  Name: 'Contoso cards',
  GUID: 'bbbbbbbb-0000-4000-8000-000000000001',
  Label: 'Restricted',
}

const renderPage = (currentTenant) => {
  const { unmount } = renderWithProviders(<Page />, {
    settings: settingsWith({ currentTenant }),
  })
  unmount()
  return tableProps.current
}

beforeEach(() => {
  api.post = postResult()
  api.get = getResult()
})

describe('Auto-labeling policy templates page', () => {
  it('is a global page: its layout does not need a tenant', () => {
    expect(Page.getLayout(<div />).props.usesTenant).toBe(false)
  })

  it('sits in the Auto-labeling Policies tab bar', () => {
    const layout = Page.getLayout(<div />)
    expect(
      layout.props.children.props.tabOptions.map((tab) => tab.path)
    ).toEqual([
      '/security/compliance/auto-label-policies',
      '/security/compliance/auto-label-policy-templates',
    ])
  })

  it('lists templates with one query key and without a tenant or group, whatever is selected', () => {
    for (const selection of ['contoso.com', 'AllTenants', 'group:finance']) {
      const props = renderPage(selection)
      expect(props.apiUrl).toBe('/api/ListAutoSensitivityLabelPolicyTemplates')
      expect(props.queryKey).toBe('ListAutoSensitivityLabelPolicyTemplates')
      expect(props.tenantInTitle).toBe(false)
      expect(props.apiData).toHaveProperty('tenantFilter', undefined)
      expect(props.apiData).toHaveProperty('tenantGroup', undefined)
    }
  })

  it('shows the plain-words summary columns and the rules in the flyout', () => {
    const props = renderPage('contoso.com')
    expect(props.simpleColumns).toEqual([
      'Name',
      'Label',
      'RuleCount',
      'Locations',
      'ReplacesExistingLabels',
      'GUID',
    ])
    expect(props.offCanvas.extendedInfoFields).toContain('Rules')
    expect(props.offCanvas.actions).toBe(props.actions)
  })

  it('offers adding a template from JSON to technicians who can write labels, and posts the pasted JSON', async () => {
    const user = userEvent.setup()
    renderWithProviders(<Page />, {
      settings: settingsWith({ currentTenant: 'group:finance' }),
    })
    const button = screen.getByRole('button', {
      name: 'Add Template from JSON',
    })
    expect(button.getAttribute('data-permissions')).toBe(
      'Security.SensitivityLabel.ReadWrite'
    )
    await user.click(button)
    const field = await screen.findByLabelText(/Template \(JSON\)/, {
      selector: 'textarea',
    })
    fireEvent.change(field, { target: { value: '{"Name":"Contoso cards"}' } })
    await user.click(screen.getByRole('button', { name: 'Confirm' }))
    await waitFor(() => expect(api.post.mutate).toHaveBeenCalledTimes(1))
    const call = api.post.mutate.mock.calls[0][0]
    expect(call.url).toBe('/api/AddAutoSensitivityLabelPolicyTemplate')
    expect(call.data).toEqual({ PowerShellCommand: '{"Name":"Contoso cards"}' })
    expect(
      ApiPostCall.mock.calls.some(([options]) =>
        options.relatedQueryKeys?.includes(
          'ListAutoSensitivityLabelPolicyTemplates*'
        )
      )
    ).toBe(true)
  })

  it('offers deploying a template to technicians who can write labels, beside adding one, and opens the deploy drawer', async () => {
    const user = userEvent.setup()
    renderWithProviders(<Page />, {
      settings: settingsWith({ currentTenant: 'group:finance' }),
    })
    const deploy = screen.getByRole('button', {
      name: 'Deploy Auto-labeling Policy',
    })
    expect(deploy.getAttribute('data-permissions')).toBe(
      'Security.SensitivityLabel.ReadWrite'
    )
    expect(
      screen.getByRole('button', { name: 'Add Template from JSON' })
    ).toBeTruthy()
    await user.click(deploy)
    expect(
      screen.getByRole('heading', { name: 'Deploy Auto-labeling Policy' })
    ).toBeTruthy()
    expect(
      screen.getByText(
        /created in simulation.*A deploy never turns a policy on/
      )
    ).toBeTruthy()
  })

  it('deletes one template by its ID only, even with a tenant group selected', async () => {
    const remove = renderPage('group:finance').actions.find(
      (entry) => entry.label === 'Delete Template'
    )
    expect(remove.hideBulk).toBe(true)
    expect(remove.color).toBe('danger')
    expect(remove.relatedQueryKeys).toContain(
      'ListAutoSensitivityLabelPolicyTemplates*'
    )

    const user = userEvent.setup()
    renderWithProviders(
      <CippApiDialog
        createDialog={{ open: true, handleClose: vi.fn() }}
        title="Confirmation"
        api={remove}
        row={template}
      />,
      { settings: settingsWith({ currentTenant: 'group:finance' }) }
    )
    expect(
      screen.getByText(
        'Delete the template for auto-labeling policy Contoso cards? Auto-labeling policies in tenants are not changed.'
      )
    ).toBeTruthy()
    await user.click(screen.getByRole('button', { name: 'Confirm' }))
    await waitFor(() => expect(api.post.mutate).toHaveBeenCalledTimes(1))
    const call = api.post.mutate.mock.calls[0][0]
    expect(call.url).toBe('/api/RemoveAutoSensitivityLabelPolicyTemplate')
    expect(call.bulkRequest).toBe(false)
    expect(call.data).toEqual({ ID: template.GUID })
  })
})
