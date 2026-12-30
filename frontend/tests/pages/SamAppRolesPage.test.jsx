import React, { useState } from 'react'
import { describe, it, expect, vi, beforeEach } from 'vitest'
import { act, fireEvent, screen, waitFor } from '@testing-library/react'
import axios from 'axios'
import { renderWithProviders } from '../test-utils'

vi.mock('axios', () => ({ default: { get: vi.fn(), post: vi.fn() }, isAxiosError: () => false }))
vi.mock('../../src/utils/cippVersion', () => ({ buildVersionedHeaders: async () => ({}) }))
vi.mock('../../src/layouts/index', () => ({ Layout: ({ children }) => children }))
vi.mock('../../src/layouts/TabbedLayout', () => ({ TabbedLayout: ({ children }) => children }))
vi.mock('../../src/components/CippComponents/CippHead', () => ({ CippHead: () => null }))
vi.mock('../../src/components/CippComponents/CippApiResults', () => ({ CippApiResults: () => null }))
vi.mock('../../src/components/CippComponents/CippFormTenantSelector', () => ({
  CippFormTenantSelector: () => null,
}))
vi.mock('../../src/components/CippComponents/CippFormComponent', () => ({
  default: ({ formControl, name }) => {
    const roles = formControl.watch(name) ?? []
    const set = (value) => formControl.setValue(name, value, { shouldDirty: true })
    return (
      <>
        <div data-testid="roles">{roles.map((role) => role.label).join()}</div>
        <button type="button" onClick={() => set([...roles, { label: `Role ${roles.length + 1}` }])}>
          Add
        </button>
        <button type="button" onClick={() => set(roles.slice(0, -1))}>
          Remove
        </button>
      </>
    )
  },
}))

import Page from '../../src/pages/cipp/advanced/authentication/sam-app-roles.jsx'

let stored
let setOpen
let finishSave

const click = (name) => fireEvent.click(screen.getByRole('button', { name }))
const pause = (ms) => act(() => new Promise((resolve) => setTimeout(resolve, ms)))
const expectRoles = (roles) =>
  waitFor(() => expect(screen.getByTestId('roles')).toHaveTextContent(new RegExp(`^${roles}$`)))
const submitRoles = async () => {
  await waitFor(() => expect(screen.getByRole('button', { name: 'Submit' })).toBeEnabled())
  const saves = axios.post.mock.calls.length
  click('Submit')
  await waitFor(() => expect(axios.post).toHaveBeenCalledTimes(saves + 1))
}
const save = async () => {
  await submitRoles()
  await act(async () => finishSave())
}
const reopen = () => {
  act(() => setOpen(false))
  act(() => setOpen(true))
}

describe('SAM App Roles page', () => {
  beforeEach(async () => {
    stored = [{ label: 'Role 1' }]
    axios.get.mockReset().mockImplementation(async (url) => ({
      data: url === '/api/ExecSAMRoles' ? { Roles: stored, Tenants: [] } : [],
    }))
    axios.post.mockReset().mockImplementation(
      (_url, body) =>
        new Promise((resolve) => {
          finishSave = () => {
            stored = body.Roles
            resolve({ data: { Results: 'Saved' } })
          }
        })
    )
    const Harness = () => {
      const [open, set] = useState(true)
      setOpen = set
      return open ? <Page /> : null
    }
    renderWithProviders(<Harness />)
    await expectRoles('Role 1')
    click('Add')
  })

  // The reload that follows a save starts a second later
  it.each([0, 1500])('shows the saved roles on return, %i ms after a save', async (wait) => {
    await save()
    await pause(wait)
    reopen()
    await expectRoles('Role 1,Role 2')
  })

  it('keeps an edit made while the saved roles reload', async () => {
    await save()
    click('Add')
    await pause(1500)
    await expectRoles('Role 1,Role 2,Role 3')
    expect(screen.getByRole('button', { name: 'Submit' })).toBeEnabled()
  })

  it('shows the roles another admin saved once they are loaded', async () => {
    await save()
    await pause(1500)
    act(() => setOpen(false))
    stored = [...stored, { label: 'Role 3' }]
    const now = Date.now()
    const clock = vi.spyOn(Date, 'now').mockImplementation(() => now + 600000)
    act(() => setOpen(true))
    await expectRoles('Role 1,Role 2,Role 3')
    clock.mockRestore()
  })
})
