import React from 'react'
import { fireEvent, screen } from '@testing-library/react'
import { renderWithProviders } from '../../test-utils'
import { api, getResult, postResult } from '../../mocks/api-call'

// the tenant picker is stubbed: these tests pin what the drawer shows and saves
vi.mock('../../../src/api/ApiCall', async () =>
  (await import('../../mocks/api-call')).apiCallMock()
)
vi.mock(
  '../../../src/components/CippComponents/CippFormTenantSelector',
  () => ({
    CippFormTenantSelector: ({ label }) => <div>{label}</div>,
  })
)

import { CippAccountMonitorSettingsDrawer } from '../../../src/components/CippComponents/CippAccountMonitorSettingsDrawer'

const choices = getResult({
  data: {
    Results: {
      Levels: ['Low', 'Medium', 'High', 'Critical'],
      Destinations: ['Email', 'Webhook', 'PSA'],
      Rules: [
        { Id: 'SessionReuse', Label: 'Session used from two networks' },
        { Id: 'ImpossibleTravel', Label: 'Impossible travel' },
      ],
    },
  },
})
const allTenants = {
  Name: 'All Tenants',
  Tenant: 'AllTenants',
  Type: 'AllTenants',
  Source: 'AllTenants',
  EntryId: 'AllTenants',
  CaseLevel: 'High',
  RemediateLevel: '',
  ProtectedAccounts: ['svc-*@contoso.com'],
  IgnoredAccounts: ['msp-admin@*'],
  AlertDestinations: ['PSA'],
  AlertWhenBehind: true,
  AlertOnAnyFlag: true,
  DisabledRules: ['ImpossibleTravel'],
}
const inherited = {
  ...allTenants,
  Name: 'Contoso (via All Tenants)',
  Tenant: 'contoso.com',
  Type: 'Tenant',
  EntryId: 'g1',
}
const open = (props) =>
  renderWithProviders(
    <CippAccountMonitorSettingsDrawer
      visible={true}
      onClose={() => {}}
      {...props}
    />
  )
const sent = () => api.post.mutate.mock.calls.at(-1)[0]

beforeEach(() => {
  api.get = choices
  api.post = postResult()
})

describe('Account Monitoring settings drawer', () => {
  it('asks what to monitor when adding, with every rule on and all alert destinations', () => {
    open({})

    expect(screen.getByText('Add tenant')).toBeInTheDocument()
    expect(screen.getByText('Monitor')).toBeInTheDocument()
    expect(
      screen.getByRole('switch', { name: 'Impossible travel' })
    ).toBeChecked()
    fireEvent.click(screen.getByRole('button', { name: 'Save' }))
    expect(sent().data.AlertDestinations.map((d) => d.value)).toEqual([
      'Webhook',
      'Email',
      'PSA',
    ])
    expect(sent().data.DisabledRules).toEqual([])
  })

  it('saves the loaded settings of All Tenants back to the same entry', () => {
    open({ row: allTenants })

    expect(screen.queryByText('Monitor')).not.toBeInTheDocument()
    fireEvent.click(screen.getByRole('button', { name: 'Save' }))
    expect(sent()).toEqual({
      url: '/api/ExecAccountMonitorSettings',
      data: {
        Action: 'Save',
        Targets: [
          { value: 'AllTenants', label: 'All Tenants', type: 'AllTenants' },
        ],
        CaseLevel: { label: 'High', value: 'High' },
        RemediateLevel: null,
        ProtectedAccounts: [
          { label: 'svc-*@contoso.com', value: 'svc-*@contoso.com' },
        ],
        IgnoredAccounts: [{ label: 'msp-admin@*', value: 'msp-admin@*' }],
        AlertDestinations: [{ label: 'PSA', value: 'PSA' }],
        AlertWhenBehind: true,
        AlertOnAnyFlag: true,
        DisabledRules: ['ImpossibleTravel'],
      },
    })
  })

  it('removes the All Tenants rule only after a second click', () => {
    open({ row: allTenants })

    fireEvent.click(
      screen.getByRole('button', { name: 'Remove All Tenants rule' })
    )
    expect(api.post.mutate).not.toHaveBeenCalled()
    fireEvent.click(
      screen.getByRole('button', { name: 'Select again to confirm' })
    )
    expect(sent()).toEqual({
      url: '/api/ExecAccountMonitorSettings',
      data: { Action: 'Remove', EntryId: 'AllTenants' },
    })
  })

  it('gives an inherited tenant its own copy of the settings, and says what that means', () => {
    open({ row: inherited, customise: true })

    expect(
      screen.getByText(/now follows the settings of All Tenants/)
    ).toBeInTheDocument()
    expect(
      screen.queryByRole('button', { name: /Remove/ })
    ).not.toBeInTheDocument()
    fireEvent.click(screen.getByRole('button', { name: 'Save' }))
    expect(sent().data.Targets).toEqual([
      { value: 'g1', label: 'contoso.com', type: 'Tenant' },
    ])
    expect(sent().data.CaseLevel).toEqual({ label: 'High', value: 'High' })
  })

  it('saves a rule that is switched off as disabled', () => {
    open({ row: allTenants })

    fireEvent.click(
      screen.getByRole('switch', { name: 'Session used from two networks' })
    )
    fireEvent.click(screen.getByRole('button', { name: 'Save' }))
    expect(sent().data.DisabledRules).toEqual([
      'SessionReuse',
      'ImpossibleTravel',
    ])
  })
})
