import React from 'react'
import { screen, waitFor } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { renderWithProviders, settingsWith } from '../test-utils'
import { api, getResult, postResult } from '../mocks/api-call'
import { CippApiDialog } from '../../src/components/CippComponents/CippApiDialog'
import { CippOffCanvas } from '../../src/components/CippComponents/CippOffCanvas'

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

import Page from '../../src/pages/security/compliance/auto-label-policies/index.jsx'

const policy = {
  Name: 'Finance auto-label',
  Guid: 'aaaaaaaa-0000-0000-0000-000000000001',
  Label: 'Confidential / Finance',
  Mode: 'TestWithoutNotifications',
  Status: 'Simulation',
  SimulationCompleted: true,
  Exchange: 'Not included',
}

const renderPage = (currentTenant = 'contoso.com') => {
  const { unmount } = renderWithProviders(<Page />, {
    settings: settingsWith({ currentTenant }),
  })
  unmount()
  return tableProps.current
}

const action = (label) =>
  renderPage().actions.find((entry) => entry.label === label)

const offered = (row) =>
  renderPage()
    .actions.filter((entry) => !entry.condition || entry.condition(row))
    .map((entry) => entry.label)

const confirm = async (api_, row) => {
  const user = userEvent.setup()
  renderWithProviders(
    <CippApiDialog
      createDialog={{ open: true, handleClose: vi.fn() }}
      title="Confirmation"
      api={api_}
      row={row}
    />,
    { settings: settingsWith({ currentTenant: 'contoso.com' }) }
  )
  await user.click(screen.getByRole('button', { name: 'Confirm' }))
  await waitFor(() => expect(api.post.mutate).toHaveBeenCalledTimes(1))
  return api.post.mutate.mock.calls[0][0]
}

beforeEach(() => {
  api.post = postResult()
  api.get = getResult()
})

describe('Auto-labeling policies page', () => {
  it('keys the table query on the selected tenant', () => {
    expect(renderPage('contoso.com').queryKey).toBe(
      'ListAutoSensitivityLabelPolicy-contoso.com'
    )
    expect(renderPage('fabrikam.com').queryKey).toBe(
      'ListAutoSensitivityLabelPolicy-fabrikam.com'
    )
    expect(tableProps.current.apiUrl).toBe(
      '/api/ListAutoSensitivityLabelPolicy'
    )
  })

  it('keeps long conditions and nested exceptions readable in More Info', () => {
    const lines = [
      'Finance identifiers (SharePoint)',
      '  All of these:',
      '    Contains any of: Credit Card Number (High confidence), U.S. Bank Account Number (Medium confidence), U.S. Social Security Number (Medium confidence)',
      '    Except:',
      '      DocumentNameMatchesWords: draft, copy',
    ]
    renderWithProviders(
      <CippOffCanvas
        {...renderPage().offCanvas}
        actions={undefined}
        visible
        extendedData={{ ...policy, RulesInWords: lines }}
      />
    )
    const rules = screen.getByText(/Credit Card Number/)
    expect(rules).toHaveStyle({
      whiteSpace: 'pre-wrap',
      overflowWrap: 'anywhere',
    })
    expect(rules.textContent).toBe(lines.join('\n'))
  })

  it('offers the actions that fit where the policy is', () => {
    expect(offered({ ...policy })).toEqual([
      'Create template based on policy',
      'Turn on',
      'Start simulation',
      'Turn off',
      'Delete Policy',
    ])
    expect(offered({ ...policy, SimulationCompleted: false })).toEqual([
      'Create template based on policy',
      'Start simulation',
      'Turn off',
      'Delete Policy',
    ])
    expect(
      offered({
        ...policy,
        SimulationCompleted: false,
        SimulationStatus: 'Simulation could not start',
      })
    ).toEqual([
      'Create template based on policy',
      'Start simulation',
      'Turn off',
      'Delete Policy',
    ])
    expect(offered({ ...policy, Mode: 'Enable', Status: 'On' })).toEqual([
      'Create template based on policy',
      'Return to simulation',
      'Turn off',
      'Delete Policy',
    ])
    expect(offered({ ...policy, Mode: 'Disable', Status: 'Off' })).toEqual([
      'Create template based on policy',
      'Return to simulation',
      'Delete Policy',
    ])
    expect(offered({ ...policy, Mode: 'PendingDeletion' })).toEqual([])
  })

  it('saves a policy as a template by its GUID, from any state but being deleted', async () => {
    const save = action('Create template based on policy')
    expect(save.relatedQueryKeys).toContain(
      'ListAutoSensitivityLabelPolicyTemplates*'
    )
    expect(save.condition({ ...policy, Mode: 'Enable' })).toBe(true)
    expect(save.condition({ ...policy, Mode: 'PendingDeletion' })).toBe(false)
    const call = await confirm(save, policy)
    expect(
      screen.getByText(
        'Save the auto-labeling policy Finance auto-label as a template? The label, overwrite setting, All locations and every rule are kept. The mode and named sites or accounts are not.'
      )
    ).toBeTruthy()
    expect(call.url).toBe('/api/AddAutoSensitivityLabelPolicyTemplate')
    expect(call.data).toEqual({
      tenantFilter: 'contoso.com',
      Guid: policy.Guid,
    })
  })

  it('shares its tab bar with the templates page', () => {
    const tabs = Page.getLayout(<div />).props.children.props.tabOptions
    expect(tabs.map((tab) => tab.path)).toEqual([
      '/security/compliance/auto-label-policies',
      '/security/compliance/auto-label-policy-templates',
    ])
  })

  it('never offers Turn on to a policy that is on, off or has no finished simulation', () => {
    const turnOn = action('Turn on')
    expect(turnOn.condition(policy)).toBe(true)
    expect(turnOn.condition({ ...policy, SimulationCompleted: false })).toBe(
      false
    )
    expect(
      turnOn.condition({ ...policy, SimulationCompleted: undefined })
    ).toBe(false)
    expect(turnOn.condition({ ...policy, Mode: 'Enable' })).toBe(false)
    expect(turnOn.condition({ ...policy, Mode: 'Disable' })).toBe(false)
    expect(turnOn.hideBulk).toBe(true)
  })

  it('names the label before turning a policy on, and mentions mail only when the policy includes Exchange', async () => {
    const turnOn = action('Turn on')
    const call = await confirm(turnOn, policy)
    expect(
      screen.getByText(
        'Turn on the auto-labeling policy Finance auto-label? Files that match its rules get the label Confidential / Finance from now on.'
      )
    ).toBeTruthy()
    expect(call.url).toBe('/api/ExecAutoSensitivityLabelPolicyMode')
    expect(call.data).toEqual({
      tenantFilter: 'contoso.com',
      Guid: policy.Guid,
      Action: 'TurnOn',
    })
    expect(turnOn.relatedQueryKeys).toContain('ListAutoSensitivityLabelPolicy*')
    expect(turnOn.confirmText({ ...policy, Exchange: 'All' })).toContain(
      'Mail is labelled as it is sent.'
    )
    expect(
      turnOn.confirmText({ ...policy, Exchange: 'All except 2' })
    ).toContain('Mail is labelled as it is sent.')
    expect(turnOn.confirmText(policy)).not.toContain('Mail')
  })

  it('confirms mail only when the policy excludes both file locations', async () => {
    await confirm(action('Turn on'), {
      ...policy,
      Exchange: 'All',
      SharePoint: 'Not included',
      OneDrive: 'Not included',
    })
    const warning = screen.getByText(/Turn on the auto-labeling policy/)
    expect(warning).not.toHaveTextContent(/files/i)
    expect(warning).toHaveTextContent(
      'Mail that matches its rules gets the label Confidential / Finance as it is sent.'
    )
  })

  it.each([
    ['Return to simulation', 'Simulation'],
    ['Start simulation', 'StartSimulation'],
    ['Turn off', 'TurnOff'],
  ])('%s sends the %s action for the row by its GUID', async (label, sent) => {
    const call = await confirm(action(label), policy)
    expect(call.url).toBe('/api/ExecAutoSensitivityLabelPolicyMode')
    expect(call.data).toEqual({
      tenantFilter: 'contoso.com',
      Guid: policy.Guid,
      Action: sent,
    })
  })

  it('warns that labels stay on files before deleting the policy by its GUID', async () => {
    const remove = action('Delete Policy')
    expect(remove.color).toBe('danger')
    const call = await confirm(remove, policy)
    expect(
      screen.getByText(
        'Delete the auto-labeling policy Finance auto-label and its rules? Labels already applied stay on files.'
      )
    ).toBeTruthy()
    expect(call.url).toBe('/api/RemoveAutoSensitivityLabelPolicy')
    expect(call.data).toEqual({
      tenantFilter: 'contoso.com',
      Guid: policy.Guid,
    })
  })

  it('sends the individual policy GUIDs when deleting multiple rows', async () => {
    const otherPolicy = {
      ...policy,
      Name: 'Health auto-label',
      Guid: 'aaaaaaaa-0000-0000-0000-000000000002',
    }
    const call = await confirm(action('Delete Policy'), [policy, otherPolicy])
    expect(call.bulkRequest).toBe(true)
    expect(call.data).toEqual([
      { tenantFilter: 'contoso.com', Guid: policy.Guid },
      { tenantFilter: 'contoso.com', Guid: otherPolicy.Guid },
    ])
  })
})
