import React, { useState } from 'react'
import { describe, it, expect, vi, beforeEach } from 'vitest'
import { screen, waitFor } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import axios from 'axios'
import { renderWithProviders, settingsWith } from '../test-utils'
import router from '../mocks/next-router'

// real queries and saves over a fake server, everything around the cards is stubbed
vi.mock('axios', async (original) => {
  const actual = await original()
  return {
    ...actual,
    default: { ...actual.default, get: vi.fn(), post: vi.fn() },
  }
})
vi.mock('../../src/utils/cippVersion', () => ({
  buildVersionedHeaders: async () => ({}),
}))
vi.mock('../../src/layouts/index', () => ({
  Layout: ({ children }) => <>{children}</>,
}))
vi.mock('../../src/layouts/HeaderedTabbedLayout', () => ({
  HeaderedTabbedLayout: ({ children }) => <>{children}</>,
}))
vi.mock('../../src/components/CippComponents/CippCustomVariables', () => ({
  default: () => null,
}))
// like the real editor, it hands back its own version of the stored HTML when it loads
vi.mock('../../src/components/CippComponents/CippRichTextField', () => ({
  default: function RichText({ convertedName, formControl }) {
    const value = formControl.watch(convertedName)
    const set = (html) => formControl.setValue(convertedName, html)
    React.useEffect(() => {
      if (value?.includes(' </p>')) set(value.replaceAll(' </p>', '</p>'))
    }, [value])
    return (
      <>
        <output>{value}</output>
        <button onClick={() => set('<p><strong>Regards,</strong></p>')}>
          Bold
        </button>
      </>
    )
  },
}))
vi.mock('../../src/components/CippTable/CippDataTable', () => ({
  CippDataTable: ({ data, actions }) =>
    data.map((row) => (
      <button key={row.Id} onClick={() => actions[0].customFunction(row)}>
        {`Remove ${row.Name}`}
      </button>
    )),
}))

import Page from '../../src/pages/tenant/manage/edit.jsx'

const group = (name) => ({ Id: name, Name: name, GroupType: 'static' })
let server

beforeEach(() => {
  router.query = { tenantFilter: 'one.com' }
  server = {
    'one.com': { alias: 'One', groups: ['Alpha', 'Beta'], offboarding: null },
    'two.com': { alias: 'Two', groups: ['Beta'], offboarding: null },
  }
  axios.get.mockImplementation(async (url) => {
    if (url.includes('/ListTenantDetails')) {
      const domain = url.split('tenantFilter=')[1]
      if (!server[domain])
        throw { isAxiosError: true, response: { status: 500 } }
      const { alias, groups, offboarding, vacation } = server[domain]
      return {
        data: {
          id: domain,
          defaultDomainName: domain,
          customProperties: {
            Alias: alias,
            OffboardingDefaults: offboarding && JSON.stringify(offboarding),
            VacationDefaults: vacation && JSON.stringify(vacation),
          },
          Groups: groups.map(group),
        },
      }
    }
    if (url.includes('/ListTenantGroups')) {
      return { data: { Results: ['Alpha', 'Beta', 'Gamma'].map(group) } }
    }
    return { data: [] }
  })
  axios.post.mockImplementation(async (url, body) => {
    const tenant = server[body.customerId]
    if (url === '/api/EditTenant') {
      tenant.alias = body.tenantAlias
      tenant.groups = body.tenantGroups.map((g) => g.groupId)
    }
    if (url === '/api/EditTenantOffboardingDefaults')
      tenant.offboarding = body.offboardingDefaults
    if (url === '/api/EditTenantVacationDefaults')
      tenant.vacation = body.vacationDefaults
    return { data: { Results: 'Saved' } }
  })
})

const PageWithSwitcher = () => {
  const [tenant, rerender] = useState('one.com')
  const switchTo = (tenantFilter) => {
    Object.assign(router, { query: { tenantFilter } })
    rerender(tenantFilter)
  }
  return (
    <>
      <button
        onClick={() => switchTo(tenant === 'one.com' ? 'two.com' : 'one.com')}
      >
        Next tenant
      </button>
      <Page />
    </>
  )
}

const alias = () => screen.getByRole('textbox', { name: 'Tenant Alias' })
const toggle = (name) => document.querySelector(`input[name="${name}"]`)
const groups = () =>
  screen
    .queryAllByRole('button', { name: /^Remove \w+$/ })
    .map((button) => button.textContent.replace('Remove ', ''))
const saveButtons = () =>
  screen.getAllByRole('button', { name: 'Save Changes' })
const loaded = (value) => waitFor(() => expect(alias()).toHaveValue(value))
const reads = () =>
  axios.get.mock.calls.filter(([url]) => url.includes('/ListTenantDetails'))
    .length
const reload = async (action) => {
  const before = reads()
  await action()
  // a save reloads the tenant a second later
  await waitFor(() => expect(reads()).toBe(before + 1), { timeout: 3000 })
  await waitFor(() => saveButtons().forEach((b) => expect(b).toBeEnabled()))
}
const [PROPERTIES, OFFBOARDING, VACATION] = [0, 1, 2]
const save = (user, card) => reload(() => user.click(saveButtons()[card]))
const refresh = (user) =>
  reload(() =>
    user.click(
      screen
        .getByLabelText('Refresh', { selector: 'span' })
        .querySelector('button')
    )
  )
const addGroup = async (user, name) => {
  await user.click(screen.getByRole('combobox', { name: 'Add Group' }))
  await user.click(await screen.findByRole('option', { name }))
  await user.click(
    screen
      .getByLabelText('Add Group', { selector: 'span' })
      .querySelector('button')
  )
}
const openPage = async () => {
  const user = userEvent.setup()
  renderWithProviders(<PageWithSwitcher />, {
    settings: settingsWith({ currentTenant: 'one.com' }),
  })
  await loaded('One')
  return user
}

describe('Edit Tenant - unsaved input', () => {
  it('keeps the alias, groups and vacation defaults on screen when the offboarding defaults are saved', async () => {
    const user = await openPage()
    await user.type(alias(), ' typed')
    await addGroup(user, 'Gamma')
    await user.click(screen.getByRole('button', { name: 'Remove Alpha' }))
    await user.click(toggle('vacationDefaults.addUsageLocation'))
    await user.click(toggle('offboardingDefaults.KeepCopy'))
    await save(user, OFFBOARDING)

    expect(alias()).toHaveValue('One typed')
    expect(groups()).toEqual(['Beta', 'Gamma'])
    expect(toggle('vacationDefaults.addUsageLocation')).toBeChecked()
  })

  it('still removes the offboarding defaults when the alias is saved after Reset All to Off', async () => {
    server['one.com'].offboarding = { KeepCopy: true }
    const user = await openPage()
    await user.click(screen.getByRole('button', { name: 'Reset All to Off' }))
    await user.type(alias(), ' typed')
    await save(user, PROPERTIES)
    await save(user, OFFBOARDING)

    expect(server['one.com'].offboarding).toBeNull()
  })

  it('loads what changed on the server on Refresh, except into fields with unsaved input', async () => {
    server['one.com'].offboarding = { postExecution: { email: false } }
    const user = await openPage()
    await addGroup(user, 'Gamma')
    await user.click(toggle('offboardingDefaults.KeepCopy'))
    await user.click(toggle('offboardingDefaults.postExecution.psa'))
    server['one.com'] = {
      alias: 'One changed',
      groups: ['Beta'],
      offboarding: { RemoveLicenses: true, postExecution: { email: true } },
      vacation: { addUsageLocation: true },
    }
    await refresh(user)

    await loaded('One changed')
    expect(groups()).toEqual(['Beta', 'Gamma'])
    expect(toggle('offboardingDefaults.KeepCopy')).toBeChecked()
    expect(toggle('offboardingDefaults.RemoveLicenses')).toBeChecked()
    expect(toggle('offboardingDefaults.postExecution.psa')).toBeChecked()
    expect(toggle('offboardingDefaults.postExecution.email')).toBeChecked()
    expect(toggle('vacationDefaults.addUsageLocation')).toBeChecked()
  })

  it('follows the server again for a card once it is saved', async () => {
    const user = await openPage()
    await user.type(alias(), ' typed')
    await addGroup(user, 'Gamma')
    await user.click(toggle('vacationDefaults.addUsageLocation'))
    await save(user, PROPERTIES)
    await save(user, VACATION)

    server['one.com'] = { alias: 'One changed', groups: [], offboarding: null }
    await refresh(user)
    await loaded('One changed')
    expect(groups()).toEqual([])
    expect(toggle('vacationDefaults.addUsageLocation')).not.toBeChecked()
  })

  it("shows the next tenant's values, not what was typed for the previous one", async () => {
    const user = await openPage()
    await user.type(alias(), ' typed')
    await addGroup(user, 'Gamma')
    await user.click(toggle('offboardingDefaults.KeepCopy'))
    await user.click(screen.getByRole('button', { name: 'Next tenant' }))

    await loaded('Two')
    expect(groups()).toEqual(['Beta'])
    expect(toggle('offboardingDefaults.KeepCopy')).not.toBeChecked()
  })

  it('does not bring back what was changed while a tenant that failed to load was selected', async () => {
    delete server['two.com']
    const user = await openPage()
    const next = screen.getByRole('button', { name: 'Next tenant' })
    await user.click(next)
    await waitFor(() => expect(reads()).toBeGreaterThan(1))
    await waitFor(() =>
      expect(toggle('offboardingDefaults.DeleteUser')).toBeInTheDocument()
    )
    await user.click(toggle('offboardingDefaults.DeleteUser'))
    await user.click(next)

    await waitFor(() =>
      expect(toggle('offboardingDefaults.DeleteUser')).not.toBeChecked()
    )
  })

  it('loads a changed Out of Office message over one the editor only rewrote, and keeps new formatting', async () => {
    const message = () => document.querySelector('output').textContent
    server['one.com'].offboarding = { OOO: '<p>Regards, </p>' }
    const user = await openPage()
    await waitFor(() => expect(message()).toBe('<p>Regards,</p>'))
    server['one.com'].offboarding = { OOO: '<p>Changed</p>' }
    await refresh(user)
    await waitFor(() => expect(message()).toBe('<p>Changed</p>'))

    server['one.com'].offboarding = { OOO: '<p>Regards,</p>' }
    await refresh(user)
    await user.click(screen.getByRole('button', { name: 'Bold' }))
    await user.type(alias(), ' typed')
    await save(user, PROPERTIES)
    expect(message()).toBe('<p><strong>Regards,</strong></p>')
  })
})
