import React from 'react'
import { fireEvent, screen } from '@testing-library/react'
import { renderWithProviders } from '../test-utils'
import { api, getResult, postResult } from '../mocks/api-call'

// the tenant picker is stubbed: these tests pin what the page loads, shows and saves
vi.mock('../../src/api/ApiCall', async () =>
  (await import('../mocks/api-call')).apiCallMock()
)
vi.mock('../../src/components/CippComponents/CippFormTenantSelector', () => ({
  CippFormTenantSelector: ({ label }) => <div>{label}</div>,
}))

import SettingsPage from '../../src/pages/identity/administration/bec/monitoring-settings.jsx'
import BecDefaultsPage from '../../src/pages/cipp/settings/bec-remediation/index.jsx'

const settingsResult = (overrides = {}) =>
  getResult({
    data: {
      Results: {
        IncludedTenants: [],
        ExcludedTenants: [],
        CaseLevel: '',
        RemediateLevel: '',
        ProtectedAccounts: [],
        AlertDestinations: ['Email', 'Webhook', 'PSA'],
        AlertWhenBehind: false,
        Rules: [
          {
            Id: 'SessionReuse',
            Label: 'Same session, two networks',
            Enabled: true,
          },
          { Id: 'ImpossibleTravel', Label: 'Impossible travel', Enabled: true },
          {
            Id: 'SprayThenSuccess',
            Label: 'Sign-in from an address that had just failed for others',
            Enabled: true,
          },
        ],
        Levels: ['Low', 'Medium', 'High', 'Critical'],
        ...overrides,
      },
    },
  })
const savedSettings = settingsResult({
  IncludedTenants: [{ value: 'g1', label: 'Contoso', type: 'Tenant' }],
  CaseLevel: 'Medium',
  ProtectedAccounts: ['breakglass@contoso.com'],
  AlertDestinations: ['PSA'],
  AlertWhenBehind: true,
  Rules: [
    { Id: 'SessionReuse', Label: 'Same session, two networks', Enabled: true },
    { Id: 'ImpossibleTravel', Label: 'Impossible travel', Enabled: false },
  ],
})
const nothingSaved = settingsResult()
const becDefaults = getResult({
  data: {
    Results: [
      {
        Id: 'RevokeSessions',
        Label: 'Revoke sessions',
        Description: 'Signs the user out everywhere.',
        Impact: 'High',
        DefaultSelected: true,
      },
      {
        Id: 'ResetPassword',
        Label: 'Reset password',
        Description: 'Sets a new random password.',
        Impact: 'Critical',
        DefaultSelected: false,
      },
    ],
  },
})
const idle = getResult({ isSuccess: false })
const route = (settings) => (opts) =>
  opts?.url?.startsWith('/api/ExecBECRemediationDefaults')
    ? becDefaults
    : opts?.url?.startsWith('/api/ExecAccountMonitorSettings')
      ? settings
      : idle

beforeEach(() => {
  api.post = postResult()
})

describe('Account Monitoring settings tab', () => {
  it('saves the loaded settings back unchanged when nothing was edited', () => {
    api.get = route(savedSettings)
    renderWithProviders(<SettingsPage />)
    fireEvent.click(screen.getAllByRole('button', { name: 'Save' })[0])

    expect(api.post.mutate).toHaveBeenCalledWith({
      url: '/api/ExecAccountMonitorSettings',
      data: {
        IncludedTenants: [{ value: 'g1', label: 'Contoso', type: 'Tenant' }],
        ExcludedTenants: [],
        CaseLevel: { label: 'Medium', value: 'Medium' },
        RemediateLevel: null,
        ProtectedAccounts: [
          { label: 'breakglass@contoso.com', value: 'breakglass@contoso.com' },
        ],
        AlertDestinations: [{ label: 'PSA', value: 'PSA' }],
        AlertWhenBehind: true,
        DisabledRules: ['ImpossibleTravel'],
      },
    })
  })

  it('switches a rule off and saves it as disabled', () => {
    api.get = route(nothingSaved)
    renderWithProviders(<SettingsPage />)
    fireEvent.click(
      screen.getByRole('switch', { name: 'Same session, two networks' })
    )
    fireEvent.click(screen.getAllByRole('button', { name: 'Save' })[0])

    expect(api.post.mutate.mock.calls[0][0].data.DisabledRules).toEqual([
      'SessionReuse',
    ])
  })

  it('does not show a rule name that contains "failed" as an error', () => {
    api.get = route(nothingSaved)
    renderWithProviders(<SettingsPage />)

    expect(screen.queryByRole('alert')).not.toBeInTheDocument()
    expect(
      screen.getByRole('switch', {
        name: 'Sign-in from an address that had just failed for others',
      })
    ).toBeInTheDocument()
  })

  it('offers the alert destinations and the logs-behind alert', () => {
    api.get = route(nothingSaved)
    renderWithProviders(<SettingsPage />)

    expect(
      screen.getAllByLabelText('Alert destinations').length
    ).toBeGreaterThan(0)
    expect(
      screen.getByRole('switch', {
        name: 'Alert when logs ingestion is failing or behind more than 1 hour',
      })
    ).not.toBeChecked()
  })

  it('leaves both levels empty until one is chosen', () => {
    api.get = route(nothingSaved)
    renderWithProviders(<SettingsPage />)
    fireEvent.click(screen.getAllByRole('button', { name: 'Save' })[0])

    const sent = api.post.mutate.mock.calls[0][0].data
    expect(sent.CaseLevel).toBeNull()
    expect(sent.RemediateLevel).toBeNull()
  })

  it('shows every setting and says that nobody reviews flagged accounts', () => {
    api.get = route(nothingSaved)
    renderWithProviders(<SettingsPage />)

    expect(
      screen.queryByText(/Nothing is monitored until/)
    ).not.toBeInTheDocument()
    expect(screen.getByText(/Use \* as a wildcard/)).toBeInTheDocument()
    expect(screen.getByText('Included tenants')).toBeInTheDocument()
    expect(screen.getByText('Excluded tenants')).toBeInTheDocument()
    for (const label of [
      'Start a BEC investigation from level',
      'Also remediate automatically from level',
      'Accounts excluded from automatic remediation',
    ]) {
      expect(screen.getAllByLabelText(label).length).toBeGreaterThan(0)
    }
    expect(
      screen.getByText(/Nobody at CyberDrain reviews flagged accounts/)
    ).toBeInTheDocument()
  })

  it('shows the remediation actions as switches on the tab itself', () => {
    api.get = route(nothingSaved)
    renderWithProviders(<SettingsPage />)

    expect(
      screen.getByRole('switch', { name: 'Revoke sessions' })
    ).toBeChecked()
    expect(
      screen.getByRole('switch', { name: 'Reset password' })
    ).not.toBeChecked()
  })
})

describe('BEC remediation defaults card', () => {
  it('still loads the saved defaults and saves the switches that are on', () => {
    api.get = route(nothingSaved)
    renderWithProviders(<BecDefaultsPage />)

    expect(
      screen.getByRole('switch', { name: 'Revoke sessions' })
    ).toBeChecked()
    fireEvent.click(screen.getByRole('switch', { name: 'Reset password' }))
    fireEvent.click(screen.getByRole('button', { name: 'Save' }))

    expect(api.post.mutate).toHaveBeenCalledWith({
      url: '/api/ExecBECRemediationDefaults',
      data: { DefaultActions: ['RevokeSessions', 'ResetPassword'] },
    })
  })
})
