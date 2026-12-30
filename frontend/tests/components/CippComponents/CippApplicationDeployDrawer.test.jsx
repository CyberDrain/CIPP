import React from 'react'
import { describe, it, expect, vi, beforeEach } from 'vitest'
import { screen, waitFor } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { renderWithProviders } from '../../test-utils'

vi.mock('../../../src/api/ApiCall', async () =>
  (await import('../../mocks/api-call')).apiCallMock()
)
import { api, getResult, postResult } from '../../mocks/api-call'

vi.mock('../../../src/components/CippComponents/CippApiResults', () => ({
  CippApiResults: () => null,
}))
vi.mock('../../../src/components/CippComponents/CippOffCanvas', () => ({
  CippOffCanvas: ({ visible, children, footer }) =>
    visible ? (
      <div>
        {children}
        {footer}
      </div>
    ) : null,
}))

import { CippApplicationDeployDrawer } from '../../../src/components/CippComponents/CippApplicationDeployDrawer'

const openDrawer = async () => {
  const user = userEvent.setup()
  renderWithProviders(<CippApplicationDeployDrawer />)
  await user.click(screen.getByRole('button', { name: 'Add Application' }))
  await screen.findByText(/Test tenant/)
  return user
}
const pick = async (user, field, option) => {
  await user.click(screen.getByRole('combobox', { name: field }))
  await user.click(await screen.findByRole('option', { name: option }))
}
const deploy = (user) => user.click(screen.getByRole('button', { name: 'Deploy Application' }))

describe('CippApplicationDeployDrawer', () => {
  beforeEach(() => {
    const none = getResult({ isSuccess: false })
    const tenants = getResult({
      data: [{ displayName: 'Test tenant', defaultDomainName: 'testdomain.com', customerId: 'test' }],
    })
    const groups = getResult({ data: { Results: [] } })
    api.get = ({ url }) =>
      url?.startsWith('/api/ListTenants') ? tenants : url === '/api/ListTenantGroups' ? groups : none
    api.post = postResult()
  })

  it('asks for the application type instead of posting to no endpoint', async () => {
    const user = await openDrawer()
    await deploy(user)

    expect(await screen.findByText('Please select an application type')).toBeInTheDocument()
    expect(api.post.mutate).not.toHaveBeenCalled()
  }, 30000)

  it('does not queue a store app without a package, and does once it is filled in', async () => {
    const user = await openDrawer()
    await pick(user, 'Select Application Type', 'Store App')
    await deploy(user)

    expect(await screen.findByText('Package Identifier is required')).toBeInTheDocument()
    expect(screen.getByText('Application Name is required')).toBeInTheDocument()
    expect(api.post.mutate).not.toHaveBeenCalled()

    await user.type(screen.getByRole('textbox', { name: 'WinGet Package Identifier' }), '9ABC')
    await user.type(screen.getByRole('textbox', { name: 'Application Name' }), 'Notes')
    await deploy(user)

    await waitFor(() => expect(api.post.mutate).toHaveBeenCalledTimes(1))
    expect(api.post.mutate.mock.calls[0][0]).toMatchObject({
      url: '/api/AddStoreApp',
      data: {
        packagename: '9ABC',
        applicationName: 'Notes',
        selectedTenants: [{ defaultDomainName: 'testdomain.com', customerId: 'test' }],
      },
    })
  }, 60000)

  // the backend installs Stable when no channel is sent
  it('deploys Edge without a channel', async () => {
    const user = await openDrawer()
    await pick(user, 'Select Application Type', 'Microsoft Edge')
    await deploy(user)

    await waitFor(() => expect(api.post.mutate).toHaveBeenCalledTimes(1))
    expect(api.post.mutate.mock.calls[0][0].url).toBe('/api/AddEdgeApp')
  }, 30000)

  it('deploys Office from custom XML without the options that XML replaces', async () => {
    const user = await openDrawer()
    await pick(user, 'Select Application Type', 'Microsoft Office')
    await deploy(user)
    expect(await screen.findByText('Please select an update channel')).toBeInTheDocument()
    expect(api.post.mutate).not.toHaveBeenCalled()

    await user.click(screen.getByRole('switch', { name: /Use Custom XML/ }))
    await user.click(await screen.findByRole('textbox', { name: /Custom Office Configuration XML/ }))
    await user.paste('<Configuration />')
    await deploy(user)

    await waitFor(() => expect(api.post.mutate).toHaveBeenCalledTimes(1))
    expect(api.post.mutate.mock.calls[0][0].url).toBe('/api/AddOfficeApp')
  }, 60000)

  // the sections of the other types share these switches, and clear them when hidden
  it('installs Chocolatey and custom apps as system unless switched off for that type', async () => {
    const user = await openDrawer()
    const system = () => screen.getByRole('switch', { name: /Install as system/i })
    const restart = () => screen.getByRole('switch', { name: 'Disable Restart' })

    await pick(user, 'Select Application Type', 'Store App')
    expect(system()).toBeChecked()

    await pick(user, 'Select Application Type', 'Custom Application')
    expect(system()).toBeChecked()
    expect(restart()).toBeChecked()
    await user.click(system())
    await user.click(restart())

    await pick(user, 'Select Application Type', 'Chocolatey App')
    await user.type(screen.getByRole('textbox', { name: 'Chocolatey Package Name' }), 'notes')
    await user.type(screen.getByRole('textbox', { name: 'Application Name' }), 'Notes')
    await deploy(user)

    await waitFor(() => expect(api.post.mutate).toHaveBeenCalledTimes(1))
    expect(api.post.mutate.mock.calls[0][0]).toMatchObject({
      url: '/api/AddChocoApp',
      data: { InstallAsSystem: true, DisableRestart: true },
    })
  }, 60000)
})
