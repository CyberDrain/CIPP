import { act, fireEvent, screen, waitFor } from '@testing-library/react'
import { useForm } from 'react-hook-form'
import { vi } from 'vitest'
import { renderWithProviders } from '../../test-utils'
import AppApprovalTemplateForm from '../../../src/components/CippComponents/AppApprovalTemplateForm'

// Directory roles only belong on Enterprise Application templates: the backend matches the app
// by its globally unique appId only for that type.
vi.mock('../../../src/api/ApiCall', async () =>
  (await import('../../mocks/api-call')).apiCallMock()
)
vi.mock('../../../src/components/CippComponents/CippPermissionPreview', () => ({
  default: () => null,
}))
vi.mock(
  '../../../src/components/CippComponents/CippPermissionSetDrawer',
  () => ({
    CippPermissionSetDrawer: () => null,
  })
)

const exoAdmin = {
  label: 'Exchange Administrator',
  value: '29232cdf-9323-42fd-ade2-1d097af3e4de',
}

const renderForm = (props = {}) => {
  let form
  const onSubmit = vi.fn()
  const Harness = () => {
    form = useForm({ mode: 'onChange' })
    return (
      <AppApprovalTemplateForm
        formControl={form}
        updatePermissions={{ isPending: false }}
        onSubmit={onSubmit}
        {...props}
      />
    )
  }
  renderWithProviders(<Harness />)
  return { form: () => form, onSubmit }
}

const rolesField = () =>
  screen.queryByRole('combobox', { name: /Directory Roles/ })

const submit = async () => {
  const button = screen.getByRole('button', { name: /Create Template/ })
  await waitFor(() => expect(button).toBeEnabled())
  fireEvent.click(button)
}

describe('AppApprovalTemplateForm: directory roles', () => {
  it('offers directory roles only for an Enterprise Application', async () => {
    const { form } = renderForm()
    await waitFor(() => expect(rolesField()).toBeInTheDocument())

    act(() => form().setValue('appType', 'GalleryTemplate'))
    await waitFor(() => expect(rolesField()).not.toBeInTheDocument())

    act(() => form().setValue('appType', 'ApplicationManifest'))
    await waitFor(() => expect(rolesField()).not.toBeInTheDocument())
  })

  it('labels a risky built-in role with its impact, as the manual Roles picker does', async () => {
    renderForm()
    await waitFor(() => expect(rolesField()).toBeInTheDocument())

    fireEvent.change(rolesField(), { target: { value: 'Global Admin' } })

    expect(
      await screen.findByText('Global Administrator - impact Critical')
    ).toBeInTheDocument()
  })

  it('sends the chosen roles as label/value pairs with an Enterprise Application', async () => {
    const { form, onSubmit } = renderForm()
    await waitFor(() => expect(rolesField()).toBeInTheDocument())
    act(() => {
      form().setValue(
        'appId',
        {
          label: 'Contoso App (app-1)',
          value: 'app-1',
          addedFields: { displayName: 'Contoso App' },
        },
        { shouldValidate: true }
      )
      form().setValue(
        'permissionSetId',
        { label: 'Set', value: 'set-1', addedFields: { Permissions: {} } },
        { shouldValidate: true }
      )
      form().setValue('directoryRoles', [{ ...exoAdmin, extra: 'dropped' }])
    })

    await submit()

    await waitFor(() => expect(onSubmit).toHaveBeenCalledTimes(1))
    expect(onSubmit.mock.calls[0][0].DirectoryRoles).toEqual([exoAdmin])
  })

  it('never sends roles with an Application Manifest', async () => {
    const { form, onSubmit } = renderForm()
    await waitFor(() => expect(rolesField()).toBeInTheDocument())
    act(() => {
      form().setValue('appType', 'ApplicationManifest')
      form().setValue('applicationManifest', '{"displayName":"Contoso App"}', {
        shouldValidate: true,
      })
      form().setValue('directoryRoles', [exoAdmin])
    })

    await submit()

    await waitFor(() => expect(onSubmit).toHaveBeenCalledTimes(1))
    expect(onSubmit.mock.calls[0][0]).not.toHaveProperty('DirectoryRoles')
  })

  it('loads the saved roles when editing a template', async () => {
    const { form } = renderForm({
      isEditing: true,
      templateData: [
        {
          TemplateId: 't1',
          TemplateName: 'Contoso App Template',
          AppType: 'EnterpriseApp',
          AppId: 'app-1',
          AppName: 'Contoso App',
          PermissionSetId: 'set-1',
          DirectoryRoles: [exoAdmin],
        },
      ],
    })

    await waitFor(() =>
      expect(form().getValues('directoryRoles')).toEqual([exoAdmin])
    )
    expect(
      await screen.findByText('Exchange Administrator')
    ).toBeInTheDocument()
  })
})
