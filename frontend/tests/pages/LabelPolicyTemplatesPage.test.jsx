import React from 'react'
import { screen, waitFor } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { renderWithProviders, settingsWith } from '../test-utils'
import { api, getResult, postResult } from '../mocks/api-call'
import { CippApiDialog } from '../../src/components/CippComponents/CippApiDialog'

const tableProps = vi.hoisted(() => ({ current: null }))
vi.mock('../../src/api/ApiCall', async () =>
  (await import('../mocks/api-call')).apiCallMock()
)
vi.mock('../../src/components/CippComponents/CippTablePage.jsx', () => ({
  CippTablePage: (props) => {
    tableProps.current = props
    return <div data-testid="table-page-stub" />
  },
}))

import Page from '../../src/pages/security/compliance/label-policy-templates/index.jsx'

const template = {
  Name: 'UMB Labels',
  GUID: 'bbbbbbbb-0000-4000-8000-000000000001',
  Labels: [{ DisplayName: 'Internal' }],
  ExchangeLocation: ['All'],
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

describe('Sensitivity label policy templates page', () => {
  it('is a global page: its layout does not need a tenant', () => {
    expect(Page.getLayout(<div />).props.usesTenant).toBe(false)
  })

  it('lists templates with one query key and without a tenant or group, whatever is selected', () => {
    for (const selection of ['contoso.com', 'AllTenants', 'group:finance']) {
      const props = renderPage(selection)
      expect(props.apiUrl).toBe('/api/ListSensitivityLabelPolicyTemplates')
      expect(props.queryKey).toBe('ListSensitivityLabelPolicyTemplates')
      expect(props.tenantInTitle).toBe(false)
      expect(props.apiData).toHaveProperty('tenantFilter', undefined)
      expect(props.apiData).toHaveProperty('tenantGroup', undefined)
    }
  })

  it('offers the deploy drawer for label policy templates to technicians who can write labels', () => {
    const button = renderPage('contoso.com').cardButton
    expect(button.props.mode).toBe('SensitivityLabelPolicy')
    expect(button.props.requiredPermissions).toEqual([
      'Security.SensitivityLabel.ReadWrite',
    ])
  })

  it('deletes one template by its ID only, even with a tenant group selected', async () => {
    const remove = renderPage('group:finance').actions.find(
      (entry) => entry.label === 'Delete Template'
    )
    expect(remove.hideBulk).toBe(true)
    expect(remove.color).toBe('danger')
    expect(remove.relatedQueryKeys).toContain(
      'ListSensitivityLabelPolicyTemplates*'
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
        'Delete the template for label policy UMB Labels? Label policies in tenants are not changed.'
      )
    ).toBeTruthy()
    await user.click(screen.getByRole('button', { name: 'Confirm' }))
    await waitFor(() => expect(api.post.mutate).toHaveBeenCalledTimes(1))
    const call = api.post.mutate.mock.calls[0][0]
    expect(call.url).toBe('/api/RemoveSensitivityLabelPolicyTemplate')
    expect(call.bulkRequest).toBe(false)
    expect(call.data).toEqual({ ID: template.GUID })
  })
})
