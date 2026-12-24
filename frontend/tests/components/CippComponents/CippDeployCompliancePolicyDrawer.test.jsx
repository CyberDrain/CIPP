import React from 'react'
import { act, screen, waitFor } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { renderWithProviders, settingsWith } from '../../test-utils'
import {
  api,
  apiCallMock,
  getResult,
  paginatedResult,
  postResult,
} from '../../mocks/api-call'
import { CippDeployCompliancePolicyDrawer } from '../../../src/components/CippComponents/CippDeployCompliancePolicyDrawer'

const permissions = vi.hoisted(() => ({ granted: [] }))
const tracker = vi.hoisted(() => ({ props: null }))

vi.mock('../../../src/api/ApiCall', () => apiCallMock())
vi.mock('../../../src/hooks/use-permissions', () => ({
  usePermissions: () => ({
    checkPermissions: (required) =>
      required.some((entry) => permissions.granted.includes(entry)),
  }),
}))
vi.mock('../../../src/components/CippTable/CippQueueTracker', () => ({
  CippQueueTracker: (props) => {
    tracker.props = props
    return <div data-testid="queue-tracker" />
  },
}))
vi.mock('../../../src/components/CippComponents/CippApiResults', () => ({
  CippApiResults: () => null,
}))
vi.mock('../../../src/components/CippComponents/CippOffCanvas', () => ({
  CippOffCanvas: ({ visible, title, children, footer }) =>
    visible ? (
      <div data-testid="CippOffCanvas">
        <h2>{title}</h2>
        {children}
        {footer}
      </div>
    ) : null,
}))

const lockedTemplate = {
  name: 'Seven years locked',
  ExchangeLocation: 'All',
  RestrictiveRetention: true,
  GUID: 'tpl-1',
}
const templates = paginatedResult([], { data: { pages: [[lockedTemplate]] } })
const warning = /Preservation Lock cannot be undone/

async function openWithJson(user, buttonName) {
  await user.click(screen.getByRole('button', { name: buttonName }))
  await user.click(screen.getByRole('textbox', { name: 'Parameters (JSON)' }))
  await user.paste('{"Name":"Seven years","ExchangeLocation":"All"}')
}

describe('CippDeployCompliancePolicyDrawer', () => {
  beforeEach(() => {
    permissions.granted = []
    tracker.props = null
    const tenants = getResult({
      data: [
        {
          displayName: 'Test tenant',
          defaultDomainName: 'testdomain.com',
          customerId: 'test',
        },
        {
          displayName: 'Fabrikam',
          defaultDomainName: 'fabrikam.com',
          customerId: 'fabrikam',
        },
      ],
    })
    const groups = getResult()
    api.get = ({ url }) =>
      url.startsWith('/api/ListTenants') ? tenants : groups
    api.paginated = paginatedResult()
    api.post = postResult()
  })

  it('deploys a retention policy without the lock while the switch is off', async () => {
    const user = userEvent.setup()
    renderWithProviders(
      <CippDeployCompliancePolicyDrawer mode="RetentionCompliancePolicy" />
    )
    await openWithJson(user, 'Deploy Retention Policy')

    expect(
      screen.getByLabelText('Apply Preservation Lock (permanent)')
    ).not.toBeChecked()
    expect(screen.queryByText(warning)).not.toBeInTheDocument()
    expect(
      screen.queryByLabelText('I understand this cannot be undone')
    ).not.toBeInTheDocument()

    await user.click(screen.getByRole('button', { name: 'Deploy' }))
    await waitFor(() => expect(api.post.mutate).toHaveBeenCalledTimes(1))
    const { url, data } = api.post.mutate.mock.calls[0][0]
    expect(url).toBe('/api/AddRetentionCompliancePolicy')
    expect(data.PreservationLock).toBe(false)
    expect(data).not.toHaveProperty('PreservationLockConfirmed')
  }, 30000)

  it('keeps Deploy disabled until the lock is confirmed, then sends it', async () => {
    const user = userEvent.setup()
    renderWithProviders(
      <CippDeployCompliancePolicyDrawer mode="RetentionCompliancePolicy" />
    )
    await openWithJson(user, 'Deploy Retention Policy')
    await waitFor(() =>
      expect(screen.getByRole('button', { name: 'Deploy' })).toBeEnabled()
    )

    await user.click(
      screen.getByLabelText('Apply Preservation Lock (permanent)')
    )
    expect(screen.getByText(warning)).toBeInTheDocument()
    expect(screen.getByRole('button', { name: 'Deploy' })).toBeDisabled()

    await user.click(
      screen.getByLabelText('I understand this cannot be undone')
    )
    await waitFor(() =>
      expect(screen.getByRole('button', { name: 'Deploy' })).toBeEnabled()
    )
    await user.click(screen.getByRole('button', { name: 'Deploy' }))

    await waitFor(() => expect(api.post.mutate).toHaveBeenCalledTimes(1))
    const { data } = api.post.mutate.mock.calls[0][0]
    expect(data.PreservationLock).toBe(true)
    expect(data).not.toHaveProperty('PreservationLockConfirmed')
  }, 30000)

  it('asks for a fresh confirmation after a deploy that did not apply the lock', async () => {
    const mutate = vi.fn()
    api.post = function useFailingDeploy() {
      const [isError, setIsError] = React.useState(false)
      mutate.mockImplementation(() => setIsError(true))
      return postResult({ mutate, isError })
    }
    const user = userEvent.setup()
    renderWithProviders(
      <CippDeployCompliancePolicyDrawer mode="RetentionCompliancePolicy" />
    )
    await openWithJson(user, 'Deploy Retention Policy')
    await user.click(
      screen.getByLabelText('Apply Preservation Lock (permanent)')
    )
    await user.click(
      screen.getByLabelText('I understand this cannot be undone')
    )
    await user.click(screen.getByRole('button', { name: 'Deploy' }))

    await waitFor(() =>
      expect(
        screen.getByLabelText('I understand this cannot be undone')
      ).not.toBeChecked()
    )
    expect(
      screen.getByLabelText('Apply Preservation Lock (permanent)')
    ).toBeChecked()
    expect(screen.getByRole('button', { name: 'Deploy' })).toBeDisabled()
    expect(mutate).toHaveBeenCalledTimes(1)
  }, 30000)

  it('uses each confirmation once even if Deploy is activated twice before the request updates', async () => {
    const user = userEvent.setup()
    renderWithProviders(
      <CippDeployCompliancePolicyDrawer mode="RetentionCompliancePolicy" />
    )
    await openWithJson(user, 'Deploy Retention Policy')
    await user.click(
      screen.getByLabelText('Apply Preservation Lock (permanent)')
    )
    await user.click(
      screen.getByLabelText('I understand this cannot be undone')
    )

    const deploy = screen.getByRole('button', { name: 'Deploy' })
    expect(deploy).toBeEnabled()
    await act(async () => {
      deploy.click()
      deploy.click()
    })

    expect(api.post.mutate).toHaveBeenCalledTimes(1)
    expect(deploy).toBeDisabled()
  }, 30000)

  it('says a lock on a new policy may need a second deploy', async () => {
    const user = userEvent.setup()
    renderWithProviders(
      <CippDeployCompliancePolicyDrawer mode="RetentionCompliancePolicy" />
    )
    await openWithJson(user, 'Deploy Retention Policy')
    await user.click(
      screen.getByLabelText('Apply Preservation Lock (permanent)')
    )

    expect(
      screen.getByText(
        /only after the policy has finished distributing, so a second deploy with this switch on may be needed\. On an existing policy, CIPP checks the enabled setting and retention rule settings/
      )
    ).toBeInTheDocument()
  }, 30000)

  it('clears the confirmation when the lock is switched off', async () => {
    const user = userEvent.setup()
    renderWithProviders(
      <CippDeployCompliancePolicyDrawer mode="RetentionCompliancePolicy" />
    )
    await openWithJson(user, 'Deploy Retention Policy')

    await user.click(
      screen.getByLabelText('Apply Preservation Lock (permanent)')
    )
    await user.click(
      screen.getByLabelText('I understand this cannot be undone')
    )
    await user.click(
      screen.getByLabelText('Apply Preservation Lock (permanent)')
    )
    await user.click(
      screen.getByLabelText('Apply Preservation Lock (permanent)')
    )

    expect(
      screen.getByLabelText('I understand this cannot be undone')
    ).not.toBeChecked()
    expect(screen.getByRole('button', { name: 'Deploy' })).toBeDisabled()
  }, 30000)

  it.each(['the template', 'the policy JSON', 'the selected tenants'])(
    'requires fresh lock confirmation after changing %s',
    async (changedField) => {
      api.paginated = templates
      const user = userEvent.setup()
      renderWithProviders(
        <CippDeployCompliancePolicyDrawer mode="RetentionCompliancePolicy" />
      )
      await openWithJson(user, 'Deploy Retention Policy')

      const applyLock = screen.getByLabelText(
        'Apply Preservation Lock (permanent)'
      )
      await user.click(applyLock)
      const confirm = screen.getByLabelText(
        'I understand this cannot be undone'
      )
      await user.click(confirm)
      const deploy = screen.getByRole('button', { name: 'Deploy' })
      expect(deploy).toBeEnabled()

      if (changedField === 'the template') {
        await user.click(
          screen.getByRole('combobox', { name: 'Select a template (optional)' })
        )
        await user.click(
          await screen.findByRole('option', { name: 'Seven years locked' })
        )
      } else if (changedField === 'the policy JSON') {
        const parameters = screen.getByRole('textbox', {
          name: 'Parameters (JSON)',
        })
        await user.clear(parameters)
        await user.click(parameters)
        await user.paste('{"Name":"Different policy","ExchangeLocation":"All"}')
      } else {
        await user.click(
          screen.getByRole('combobox', { name: 'Select Tenants' })
        )
        await user.click(
          await screen.findByRole('option', { name: 'Fabrikam (fabrikam.com)' })
        )
      }

      expect(applyLock).toBeChecked()
      expect(confirm).not.toBeChecked()
      expect(deploy).toBeDisabled()
      expect(api.post.mutate).not.toHaveBeenCalled()

      await user.click(confirm)
      await user.click(deploy)
      expect(api.post.mutate).toHaveBeenCalledWith(
        expect.objectContaining({
          data: expect.objectContaining({ PreservationLock: true }),
        })
      )
    },
    30000
  )

  it('says a locked template is deployed without the lock unless the switch is on', async () => {
    api.paginated = templates
    const user = userEvent.setup()
    renderWithProviders(
      <CippDeployCompliancePolicyDrawer mode="RetentionCompliancePolicy" />
    )
    await user.click(
      screen.getByRole('button', { name: 'Deploy Retention Policy' })
    )
    expect(
      screen.queryByText(/captured from a policy with Preservation Lock/)
    ).not.toBeInTheDocument()

    await user.click(
      screen.getByRole('combobox', { name: 'Select a template (optional)' })
    )
    await user.click(
      await screen.findByRole('option', { name: 'Seven years locked' })
    )

    expect(
      screen.getByText(/captured from a policy with Preservation Lock/)
    ).toBeInTheDocument()
    expect(
      screen.getByLabelText('Apply Preservation Lock (permanent)')
    ).not.toBeChecked()
    await waitFor(() =>
      expect(screen.getByRole('button', { name: 'Deploy' })).toBeEnabled()
    )
    await user.click(screen.getByRole('button', { name: 'Deploy' }))

    await waitFor(() => expect(api.post.mutate).toHaveBeenCalledTimes(1))
    const { data } = api.post.mutate.mock.calls[0][0]
    expect(JSON.parse(data.PowerShellCommand).RestrictiveRetention).toBe(true)
    expect(data.PreservationLock).toBe(false)
  }, 30000)

  it('deploys a saved label policy while a tenant group is selected in the sidebar', async () => {
    const labelPolicy = {
      Name: 'Company Labels',
      Labels: [{ DisplayName: 'Internal' }],
      ExchangeLocation: ['All'],
      GUID: 'tpl-2',
    }
    const labelTemplates = paginatedResult([], {
      data: { pages: [[labelPolicy]] },
    })
    const pickerCalls = []
    api.paginated = (opts) => {
      pickerCalls.push(opts)
      return labelTemplates
    }
    const deployResult = postResult()
    const postCalls = []
    api.post = (opts) => {
      postCalls.push(opts)
      return deployResult
    }
    const user = userEvent.setup()
    renderWithProviders(
      <CippDeployCompliancePolicyDrawer mode="SensitivityLabelPolicy" />,
      { settings: settingsWith({ currentTenant: 'group:finance' }) }
    )
    await user.click(
      screen.getByRole('button', { name: 'Deploy Label Policy' })
    )
    expect(
      screen.getByRole('heading', { name: 'Deploy Sensitivity Label Policy' })
    ).toBeInTheDocument()

    await user.click(
      screen.getByRole('combobox', { name: 'Select a template (optional)' })
    )
    await user.click(
      await screen.findByRole('option', { name: 'Company Labels' })
    )
    expect(pickerCalls).toContainEqual(
      expect.objectContaining({
        url: '/api/ListSensitivityLabelPolicyTemplates',
        data: {},
      })
    )
    await user.click(screen.getByRole('combobox', { name: 'Select Tenants' }))
    await user.click(await screen.findByRole('option', { name: /Test tenant/ }))
    await waitFor(() =>
      expect(screen.getByRole('button', { name: 'Deploy' })).toBeEnabled()
    )
    await user.click(screen.getByRole('button', { name: 'Deploy' }))

    await waitFor(() => expect(deployResult.mutate).toHaveBeenCalledTimes(1))
    const { url, data } = deployResult.mutate.mock.calls[0][0]
    expect(url).toBe('/api/AddSensitivityLabelPolicy')
    expect(JSON.parse(data.PowerShellCommand)).toEqual(labelPolicy)
    expect(data.selectedTenants.map(({ value }) => value)).toEqual([
      'testdomain.com',
    ])
    expect(postCalls[0].relatedQueryKeys).toEqual([
      'ListSensitivityLabelPolicy-*',
      'ListSensitivityLabelPolicyTemplates*',
    ])
  }, 30000)

  it('deploys a saved auto-labeling template to the picked tenants and says it starts in simulation', async () => {
    const autoLabelPolicy = {
      Name: 'Regulated data',
      ApplySensitivityLabel: { DisplayName: '%RestrictedLabel%' },
      SharePointLocation: ['All'],
      Rules: [],
    }
    // The list rows are summaries: the template is their JSON text
    const autoLabelRow = {
      Name: 'Regulated data',
      Label: '%RestrictedLabel%',
      RuleCount: 0,
      Locations: 'All of SharePoint',
      GUID: 'tpl-3',
      JSON: JSON.stringify(autoLabelPolicy),
    }
    const autoLabelTemplates = paginatedResult([], {
      data: { pages: [[autoLabelRow]] },
    })
    const pickerCalls = []
    api.paginated = (opts) => {
      pickerCalls.push(opts)
      return autoLabelTemplates
    }
    const deployResult = postResult()
    const postCalls = []
    api.post = (opts) => {
      postCalls.push(opts)
      return deployResult
    }
    const user = userEvent.setup()
    renderWithProviders(
      <CippDeployCompliancePolicyDrawer mode="AutoSensitivityLabelPolicy" />,
      { settings: settingsWith({ currentTenant: 'group:finance' }) }
    )
    await user.click(
      screen.getByRole('button', { name: 'Deploy Auto-labeling Policy' })
    )
    expect(
      screen.getByRole('heading', { name: 'Deploy Auto-labeling Policy' })
    ).toBeInTheDocument()
    expect(
      screen.getByText(/A deploy never turns a policy on/)
    ).toBeInTheDocument()
    expect(screen.getByRole('alert')).toHaveTextContent(
      /CIPP adds missing locations and rules/
    )
    expect(screen.getByRole('alert')).toHaveTextContent(
      /replaces the entire condition, including any edits made in Purview/
    )
    expect(screen.getByRole('alert')).toHaveTextContent(/turn rules on or off/)
    expect(
      screen.getByText(
        /A new policy is created in simulation, and its simulation starts/
      )
    ).toBeInTheDocument()
    expect(
      screen.getByText(/If the policy is on, the change applies at once/)
    ).toBeInTheDocument()
    expect(screen.queryByLabelText(/mode/i)).not.toBeInTheDocument()

    await user.click(
      screen.getByRole('combobox', { name: 'Select a template (optional)' })
    )
    await user.click(
      await screen.findByRole('option', { name: 'Regulated data' })
    )
    expect(pickerCalls).toContainEqual(
      expect.objectContaining({
        url: '/api/ListAutoSensitivityLabelPolicyTemplates',
        data: {},
      })
    )
    await user.click(screen.getByRole('combobox', { name: 'Select Tenants' }))
    await user.click(await screen.findByRole('option', { name: /Test tenant/ }))
    await waitFor(() =>
      expect(screen.getByRole('button', { name: 'Deploy' })).toBeEnabled()
    )
    await user.click(screen.getByRole('button', { name: 'Deploy' }))

    await waitFor(() => expect(deployResult.mutate).toHaveBeenCalledTimes(1))
    const { url, data } = deployResult.mutate.mock.calls[0][0]
    expect(url).toBe('/api/AddAutoSensitivityLabelPolicy')
    expect(data.PowerShellCommand).toBe(autoLabelRow.JSON)
    expect(Object.keys(data).sort()).toEqual([
      'PowerShellCommand',
      'TemplateList',
      'selectedTenants',
    ])
    expect(postCalls[0].relatedQueryKeys).toEqual([
      'ListAutoSensitivityLabelPolicy-*',
      'ListAutoSensitivityLabelPolicyTemplates*',
    ])
  }, 30000)

  describe('a deploy that is queued', () => {
    const queued = postResult({
      isSuccess: true,
      data: {
        status: 202,
        data: {
          Results:
            "Queued auto-labeling policy 'Regulated data' for 3 tenants.",
          Metadata: { QueueId: 'queue-1' },
        },
      },
    })

    const openWithQueuedResponse = async (mode, mutate = vi.fn()) => {
      api.post = vi.fn(() => queued)
      renderWithProviders(<CippDeployCompliancePolicyDrawer mode={mode} />)
      await act(() => api.post.mock.lastCall[0].onResult(queued.data.data))
      return mutate
    }

    it('follows the accepted deploy in the queue tracker for a technician who can read the queue', async () => {
      permissions.granted = ['CIPP.Core.Read']
      await openWithQueuedResponse('AutoSensitivityLabelPolicy')
      expect(screen.getByTestId('queue-tracker')).toBeInTheDocument()
      expect(tracker.props).toEqual({
        queueId: 'queue-1',
        title: 'Deploy Auto-labeling Policy',
      })
    })

    it('shows no tracker to a technician who cannot read the queue, but the queue id once the drawer is open', async () => {
      permissions.granted = ['Security.SensitivityLabel.ReadWrite']
      const user = userEvent.setup()
      await openWithQueuedResponse('AutoSensitivityLabelPolicy')
      expect(screen.queryByTestId('queue-tracker')).not.toBeInTheDocument()
      await user.click(
        screen.getByRole('button', { name: 'Deploy Auto-labeling Policy' })
      )
      expect(screen.getByText('Queue ID queue-1')).toBeInTheDocument()
    })

    it('does not track a result for a mode that deploys during the request', async () => {
      permissions.granted = ['CIPP.Core.Read']
      const user = userEvent.setup()
      await openWithQueuedResponse('SensitivityLabelPolicy')
      expect(screen.queryByTestId('queue-tracker')).not.toBeInTheDocument()
      await user.click(
        screen.getByRole('button', { name: 'Deploy Label Policy' })
      )
      expect(screen.queryByText(/Queue ID/)).not.toBeInTheDocument()
    })

    it('shows no tracker before a deploy has been accepted', () => {
      permissions.granted = ['CIPP.Core.Read']
      renderWithProviders(
        <CippDeployCompliancePolicyDrawer mode="AutoSensitivityLabelPolicy" />
      )
      expect(screen.queryByTestId('queue-tracker')).not.toBeInTheDocument()
    })
  })

  describe('the All Tenants selection', () => {
    const rows = (withAll) => ({
      data: [
        ...(withAll
          ? [
              {
                displayName: '*All Tenants',
                defaultDomainName: 'AllTenants',
                customerId: 'AllTenants',
              },
            ]
          : []),
        {
          displayName: 'Test tenant',
          defaultDomainName: 'testdomain.com',
          customerId: 'test',
        },
      ],
    })
    const requested = []
    const withAllTenants = getResult(rows(true))
    const withoutAllTenants = getResult(rows(false))
    const nothing = getResult()

    beforeEach(() => {
      requested.length = 0
      api.get = ({ url }) => {
        requested.push(url)
        if (!url.startsWith('/api/ListTenants')) return nothing
        return url.includes('AllTenantSelector')
          ? withAllTenants
          : withoutAllTenants
      }
    })

    const pickTenant = async (user, mode, buttonName) => {
      renderWithProviders(<CippDeployCompliancePolicyDrawer mode={mode} />, {
        settings: settingsWith({ currentTenant: 'AllTenants' }),
      })
      await user.click(screen.getByRole('button', { name: buttonName }))
      await user.click(screen.getByRole('combobox', { name: 'Select Tenants' }))
    }

    it('never offers or preselects All Tenants for auto-labeling deploys, so a request never holds both', async () => {
      const user = userEvent.setup()
      const deployResult = postResult()
      api.post = () => deployResult
      await pickTenant(
        user,
        'AutoSensitivityLabelPolicy',
        'Deploy Auto-labeling Policy'
      )
      expect(
        await screen.findByRole('option', { name: /Test tenant/ })
      ).toBeInTheDocument()
      expect(
        screen.queryByRole('option', { name: /All Tenants/ })
      ).not.toBeInTheDocument()
      expect(screen.queryByText(/All Tenants/)).not.toBeInTheDocument()
      expect(requested.some((url) => url.includes('AllTenantSelector'))).toBe(
        false
      )
      await user.click(screen.getByRole('option', { name: /Test tenant/ }))
      await user.click(
        screen.getByRole('textbox', { name: 'Parameters (JSON)' })
      )
      await user.paste(
        '{"Name":"P","ApplySensitivityLabel":{"DisplayName":"A"}}'
      )
      await waitFor(() =>
        expect(screen.getByRole('button', { name: 'Deploy' })).toBeEnabled()
      )
      await user.click(screen.getByRole('button', { name: 'Deploy' }))
      await waitFor(() => expect(deployResult.mutate).toHaveBeenCalledTimes(1))
      expect(
        deployResult.mutate.mock.calls[0][0].data.selectedTenants.map(
          ({ value }) => value
        )
      ).toEqual(['testdomain.com'])
    })

    it('still offers All Tenants in a mode that accepts it', async () => {
      const user = userEvent.setup()
      await pickTenant(user, 'DlpCompliancePolicy', 'Deploy DLP Policy')
      expect(requested.some((url) => url.includes('AllTenantSelector'))).toBe(
        true
      )
    })
  })

  it('shows no help text in the modes that have none', async () => {
    const user = userEvent.setup()
    renderWithProviders(
      <CippDeployCompliancePolicyDrawer mode="SensitivityLabelPolicy" />
    )
    await user.click(
      screen.getByRole('button', { name: 'Deploy Label Policy' })
    )
    expect(screen.queryByRole('alert')).not.toBeInTheDocument()
  }, 30000)

  it('shows no lock controls and sends no lock field for a DLP policy', async () => {
    const user = userEvent.setup()
    renderWithProviders(
      <CippDeployCompliancePolicyDrawer mode="DlpCompliancePolicy" />
    )
    await openWithJson(user, 'Deploy DLP Policy')

    expect(
      screen.queryByLabelText('Apply Preservation Lock (permanent)')
    ).not.toBeInTheDocument()
    await user.click(screen.getByRole('button', { name: 'Deploy' }))
    await waitFor(() => expect(api.post.mutate).toHaveBeenCalledTimes(1))
    const { url, data } = api.post.mutate.mock.calls[0][0]
    expect(url).toBe('/api/AddDlpCompliancePolicy')
    expect(Object.keys(data).sort()).toEqual([
      'PowerShellCommand',
      'TemplateList',
      'selectedTenants',
    ])
  }, 30000)
})
