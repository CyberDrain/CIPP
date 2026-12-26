import { act, screen, waitFor } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { beforeEach, describe, expect, it, vi } from 'vitest'
import { renderWithProviders } from '../test-utils'
import { api, getResult, postResult } from '../mocks/api-call'

const tableProps = vi.hoisted(() => ({ current: null }))
const permissions = vi.hoisted(() => ({ granted: [] }))

vi.mock('../../src/api/ApiCall', async () =>
  (await import('../mocks/api-call')).apiCallMock()
)
vi.mock('../../src/layouts/index', () => ({ Layout: vi.fn() }))
vi.mock('../../src/hooks/use-permissions', () => ({
  usePermissions: () => ({
    checkPermissions: (required) =>
      required.some((entry) => permissions.granted.includes(entry)),
  }),
}))
vi.mock('../../src/components/CippComponents/CippTablePage.jsx', () => ({
  CippTablePage: (props) => {
    tableProps.current = props
    return props.cardButton ?? null
  },
}))
vi.mock('../../src/components/CippComponents/CippOffCanvas', () => ({
  CippOffCanvas: ({ children, footer, visible, title }) =>
    visible ? (
      <div>
        <h1>{title}</h1>
        {children}
        {footer}
      </div>
    ) : null,
}))
vi.mock('../../src/components/CippComponents/CippApiResults', () => ({
  CippApiResults: () => null,
}))

import Page from '../../src/pages/security/defender/indicator-templates'

const template = {
  GUID: '11111111-2222-3333-4444-555555555555',
  templateName: 'Trusted sites',
  indicatorType: 'DomainName',
  action: 'Allowed',
  values: ['good.example', 'fine.example'],
  title: 'Trusted site',
  description: '',
  severity: 'Low',
}

const openPage = (granted = ['Security.Defender.ReadWrite']) => {
  permissions.granted = granted
  renderWithProviders(<Page />)
  return userEvent.setup()
}

const openEdit = async (row = template) => {
  const user = openPage()
  const edit = tableProps.current.actions.find(
    (action) => action.label === 'Edit Template'
  )
  act(() => edit.customFunction(row))
  await screen.findByRole('heading', {
    name: 'Edit Defender Indicator Template',
  })
  await waitFor(() =>
    expect(field('Template name')).toHaveValue(row.templateName)
  )
  return user
}

const field = (name) => screen.getByRole('textbox', { name })
const save = (name) => screen.getByRole('button', { name })
const sent = () => api.post.mutate.mock.calls[0][0]

beforeEach(() => {
  api.post = postResult()
  api.get = getResult({ isSuccess: false })
})

describe('Defender indicator templates page', () => {
  it('creates a template with each value once', async () => {
    const user = openPage()
    await user.click(screen.getByRole('button', { name: 'Add Template' }))
    await user.click(field('Template name'))
    await user.paste('Known bad')
    await user.click(screen.getByRole('radio', { name: 'Domain' }))
    await user.click(screen.getByRole('radio', { name: 'Block' }))
    await user.click(field('Title'))
    await user.paste('Bad site')
    expect(save('Save Template')).toBeDisabled()
    await user.click(field('Values'))
    await user.paste('bad.example\nbad.example\n worse.example ')
    await waitFor(() => expect(save('Save Template')).toBeEnabled())
    await user.click(save('Save Template'))

    await waitFor(() => expect(api.post.mutate).toHaveBeenCalledTimes(1))
    expect(sent().url).toBe('/api/AddDefenderIndicatorTemplate')
    expect(sent().data).toEqual({
      GUID: undefined,
      templateName: 'Known bad',
      IndicatorType: 'DomainName',
      Values: ['bad.example', 'worse.example'],
      Action: 'Block',
      Title: 'Bad site',
      Description: undefined,
      Severity: undefined,
      acknowledgeAllow: false,
    })
  })

  it('locks the type on edit and asks to acknowledge Allow again', async () => {
    const user = await openEdit()
    expect(screen.getByRole('radio', { name: 'Domain' })).toBeChecked()
    expect(screen.getByRole('radio', { name: 'Domain' })).toBeDisabled()
    expect(screen.getByRole('radio', { name: 'URL' })).toBeDisabled()
    expect(save('Update Template')).toBeDisabled()

    await user.click(
      screen.getByRole('checkbox', {
        name: 'I understand that Defender will trust 2 values on every tenant this template is deployed to.',
      })
    )
    await waitFor(() => expect(save('Update Template')).toBeEnabled())
    await user.click(save('Update Template'))

    await waitFor(() => expect(api.post.mutate).toHaveBeenCalledTimes(1))
    expect(sent().url).toBe('/api/EditDefenderIndicatorTemplate')
    expect(sent().data).toMatchObject({
      GUID: template.GUID,
      IndicatorType: 'DomainName',
      Values: ['good.example', 'fine.example'],
      Action: 'Allowed',
      Severity: 'Low',
      acknowledgeAllow: true,
    })
  })

  it('clears the acknowledgement when the values change', async () => {
    const user = await openEdit()
    const acknowledge = screen.getByRole('checkbox')
    await user.click(acknowledge)
    await user.type(field('Values'), '{Enter}more.example')
    expect(acknowledge).not.toBeChecked()
    expect(save('Update Template')).toBeDisabled()
  })

  it('saves an emptied template on edit', async () => {
    const user = await openEdit({ ...template, action: 'Block' })
    await user.clear(field('Values'))
    await waitFor(() => expect(save('Update Template')).toBeEnabled())
    await user.click(save('Update Template'))
    await waitFor(() => expect(api.post.mutate).toHaveBeenCalledTimes(1))
    expect(sent().data.Values).toEqual([])
  })

  it('says on delete that indicators stay, and offers writes only to writers', () => {
    openPage()
    const remove = tableProps.current.actions.find(
      (action) => action.label === 'Delete Template'
    )
    expect(remove.confirmText).toContain(
      'Indicators it already created stay in your tenants.'
    )
    expect(remove.confirmText).toContain('save the template with no values')
    expect(remove.data).toEqual({ ID: 'GUID' })
    expect(remove.condition(template)).toBe(true)
  })

  it('hides the writes from a read-only technician', () => {
    openPage(['Security.Defender.Read'])
    expect(
      screen.queryByRole('button', { name: 'Add Template' })
    ).not.toBeInTheDocument()
    for (const action of tableProps.current.actions) {
      expect(action.condition(template)).toBe(false)
    }
  })
})
