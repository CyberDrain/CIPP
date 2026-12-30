import React, { useEffect, useState } from 'react'
import { act, screen, waitFor } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import axios from 'axios'
import { renderWithProviders, settingsWith } from '../test-utils'
import router from '../mocks/next-router'

// The real API layer runs against this in-memory server, so a save, its cache invalidation and the
// wizard's next read are covered together. It stores what EditTenantOffboardingDefaults stores.
vi.mock('axios', async (importOriginal) => {
  const actual = await importOriginal()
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
vi.mock('../../src/components/CippTable/CippDataTable', () => ({
  CippDataTable: () => null,
}))
vi.mock('../../src/components/CippComponents/CippCustomVariables', () => ({
  default: () => null,
}))
vi.mock('../../src/components/CippComponents/CippRichTextField', () => ({
  default: () => null,
}))

import Page from '../../src/pages/tenant/manage/edit.jsx'
import { CippWizard } from '../../src/components/CippWizard/CippWizard'
import { CippTenantStep } from '../../src/components/CippWizard/CippTenantStep'
import { CippWizardOffboarding } from '../../src/components/CippWizard/CippWizardOffboarding'
import { CippWizardConfirmation } from '../../src/components/CippWizard/CippWizardConfirmation'

const TENANT = 'testdomain.com'
const server = { defaults: null, submitted: null }

const answer = (url) => {
  if (url.startsWith('/api/ListTenantDetails')) {
    return {
      id: 'tenant-1',
      displayName: 'Test Tenant',
      customProperties: server.defaults
        ? { OffboardingDefaults: server.defaults }
        : {},
      Groups: [],
    }
  }
  if (url.startsWith('/api/ListTenants')) {
    return [
      {
        customerId: 'tenant-1',
        defaultDomainName: TENANT,
        displayName: 'Test Tenant',
        offboardingDefaults: JSON.parse(server.defaults),
      },
    ]
  }
  if (url.startsWith('/api/ListTenantGroups')) return { Results: [] }
  return []
}

const steps = [
  {
    title: 'Tenant',
    component: CippTenantStep,
    componentProps: {
      allTenants: false,
      type: 'single',
      includeTenantDefaults: true,
    },
  },
  { title: 'Options', component: CippWizardOffboarding },
  { title: 'Confirm', component: CippWizardConfirmation },
]

const viewRef = { current: null }
const show = (view) => act(() => viewRef.current(view))
const App = ({ userDefaults }) => {
  const [view, setView] = useState(null)
  useEffect(() => {
    viewRef.current = setView
  }, [])
  if (view === 'edit') return <Page />
  if (view === 'wizard') {
    return (
      <CippWizard
        steps={steps}
        postUrl="/api/ExecOffboardUser"
        initialState={{
          ...userDefaults,
          user: [{ value: 'leaver@testdomain.com' }],
        }}
      />
    )
  }
  return null
}

const start = (userDefaults) => {
  router.query = {}
  renderWithProviders(<App userDefaults={userDefaults} />, {
    settings: settingsWith({
      currentTenant: TENANT,
      offboardingDefaults: userDefaults,
    }),
  })
}

const openEditor = async () => {
  await show('edit')
  await screen.findByRole('button', { name: 'Reset All to Off' })
  await waitFor(() => expect(saveButton()).toBeEnabled())
}
const toggle = (name) =>
  document.querySelector(`input[name="offboardingDefaults.${name}"]`)
// Alias card, offboarding card, vacation card
const saveButton = () =>
  screen.getAllByRole('button', { name: 'Save Changes' })[1]
const save = async (user) => {
  const before = axios.post.mock.calls.length
  await user.click(saveButton())
  await waitFor(() =>
    expect(axios.post.mock.calls.length).toBeGreaterThan(before)
  )
  // ApiPostCall invalidates its related queries a second after a success
  await act(() => new Promise((resolve) => setTimeout(resolve, 1200)))
}
const openWizard = async (user) => {
  await show('wizard')
  await waitFor(() =>
    expect(screen.getByRole('combobox')).toHaveValue(`Test Tenant (${TENANT})`)
  )
  await user.click(screen.getByRole('button', { name: 'Next Step' }))
  await screen.findByText('Offboarding Settings')
}
const submitWizard = async (user) => {
  await user.click(screen.getByRole('button', { name: 'Next Step' }))
  await user.click(await screen.findByRole('button', { name: 'Submit' }))
  await waitFor(() => expect(server.submitted).not.toBeNull())
}

describe('Tenant offboarding defaults, from Edit Tenant to the submitted offboarding', () => {
  beforeEach(() => {
    vi.clearAllMocks()
    server.defaults = null
    server.submitted = null
    axios.get.mockImplementation(async (url) => {
      const data = answer(url)
      // Slow enough that a cached tenant list is on screen before its refetch answers
      await new Promise((resolve) => setTimeout(resolve, 100))
      return { data }
    })
    axios.post.mockImplementation(async (url, data) => {
      if (url === '/api/EditTenantOffboardingDefaults') {
        server.defaults = data.offboardingDefaults
          ? JSON.stringify(data.offboardingDefaults)
          : null
      }
      if (url === '/api/ExecOffboardUser')
        server.submitted = JSON.parse(JSON.stringify(data))
      return { data: { Results: 'ok' } }
    })
  })

  it('uses the user defaults when the tenant has none saved', async () => {
    const user = userEvent.setup()
    start({ ConvertToShared: true })
    await openWizard(user)
    expect(screen.getByText('Using User Defaults')).toBeInTheDocument()
    await submitWizard(user)
    expect(server.submitted.ConvertToShared).toBe(true)
  })

  it('keeps an option off that is on globally, with another left on', async () => {
    const user = userEvent.setup()
    start({ ConvertToShared: true, RemoveLicenses: true })
    await openEditor()
    await user.click(toggle('RemoveLicenses'))
    await save(user)
    await openWizard(user)
    expect(screen.getByText('Using Tenant Defaults')).toBeInTheDocument()
    await submitWizard(user)
    expect(server.submitted).toMatchObject({
      ConvertToShared: false,
      RemoveLicenses: true,
    })
  })

  it('keeps everything off when the tenant saves every option off', async () => {
    const user = userEvent.setup()
    start({ ConvertToShared: true })
    await openEditor()
    await save(user)
    await openWizard(user)
    expect(screen.getByText('Using Tenant Defaults')).toBeInTheDocument()
    await submitWizard(user)
    expect(server.submitted.ConvertToShared).toBe(false)
  })

  it('applies a saved override in a wizard whose tenant list was already loaded', async () => {
    const user = userEvent.setup()
    start({ ConvertToShared: true })
    await openWizard(user)
    await openEditor()
    await save(user)
    await openWizard(user)
    expect(screen.getByText('Using Tenant Defaults')).toBeInTheDocument()
    await submitWizard(user)
    expect(server.submitted.ConvertToShared).toBe(false)
  })

  it('leaves off an option the saved tenant defaults do not mention', async () => {
    const user = userEvent.setup()
    server.defaults = JSON.stringify({
      ConvertToShared: false,
      RemoveLicenses: true,
    })
    start({ RemoveRoles: true, postExecution: { psa: true } })
    await openWizard(user)
    await submitWizard(user)
    expect(server.submitted.RemoveLicenses).toBe(true)
    expect(server.submitted.RemoveRoles).not.toBe(true)
    expect(server.submitted.postExecution?.psa).not.toBe(true)
  })

  it('returns to the user defaults after Reset All to Off and Save Changes', async () => {
    const user = userEvent.setup()
    server.defaults = JSON.stringify({ ConvertToShared: false })
    start({ ConvertToShared: true })
    await openEditor()
    await user.click(screen.getByRole('button', { name: 'Reset All to Off' }))
    await waitFor(() => expect(saveButton()).toBeEnabled())
    await save(user)
    expect(server.defaults).toBeNull()
    await openWizard(user)
    expect(screen.getByText('Using User Defaults')).toBeInTheDocument()
  })

  it('keeps the tenant options when only the user defaults delete the user', async () => {
    const user = userEvent.setup()
    server.defaults = JSON.stringify({
      DeleteUser: false,
      ConvertToShared: true,
    })
    start({ DeleteUser: true })
    await openWizard(user)
    await submitWizard(user)
    expect(server.submitted).toMatchObject({
      DeleteUser: false,
      ConvertToShared: true,
    })
  })

  it('can save every option off after a reset on a tenant with no defaults', async () => {
    const user = userEvent.setup()
    start({ ConvertToShared: true })
    await openEditor()
    await user.click(screen.getByRole('button', { name: 'Reset All to Off' }))
    await save(user)
    expect(server.defaults).toBeNull()
    await waitFor(() => expect(saveButton()).toBeEnabled())
    await save(user)
    expect(JSON.parse(server.defaults)).toMatchObject({
      ConvertToShared: false,
    })
  })

  it('saves what is on the form when a switch is turned on after Reset All to Off', async () => {
    const user = userEvent.setup()
    server.defaults = JSON.stringify({ ConvertToShared: true })
    start({})
    await openEditor()
    await user.click(screen.getByRole('button', { name: 'Reset All to Off' }))
    await user.click(toggle('RemoveLicenses'))
    await save(user)
    expect(JSON.parse(server.defaults)).toMatchObject({
      ConvertToShared: false,
      RemoveLicenses: true,
    })
  })

  it('shows whether the tenant inherits the user defaults or has its own, even when all are off', async () => {
    const user = userEvent.setup()
    start({ ConvertToShared: true })
    await openEditor()
    expect(screen.getByText('Using User Defaults')).toBeInTheDocument()

    await save(user)
    expect(await screen.findByText('Using Tenant Defaults')).toBeInTheDocument()
    expect(screen.queryByText('Using User Defaults')).not.toBeInTheDocument()

    await user.click(screen.getByRole('button', { name: 'Reset All to Off' }))
    expect(screen.getByText(/Save Changes to remove/)).toBeInTheDocument()
    await save(user)
    expect(await screen.findByText('Using User Defaults')).toBeInTheDocument()
  })
})
