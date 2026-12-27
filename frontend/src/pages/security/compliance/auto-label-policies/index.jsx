import { Typography } from '@mui/material'
import { Layout as DashboardLayout } from '../../../../layouts/index'
import { TabbedLayout } from '../../../../layouts/TabbedLayout'
import tabOptions from './tabOptions.json'
import { CippIcons } from '../../../../utils/icon-registry'
import { CippCopyToClipBoard } from '../../../../components/CippComponents/CippCopyToClipboard'
import { CippTablePage } from '../../../../components/CippComponents/CippTablePage.jsx'
import { useSettings } from '../../../../hooks/use-settings'

const Page = () => {
  const pageTitle = 'Auto-labeling Policies'
  const apiUrl = '/api/ListAutoSensitivityLabelPolicy'
  const tenantFilter = useSettings().currentTenant

  const actions = [
    {
      label: 'Create template based on policy',
      type: 'POST',
      icon: <CippIcons.Book />,
      url: '/api/AddAutoSensitivityLabelPolicyTemplate',
      data: {
        Guid: 'Guid',
      },
      confirmText:
        'Save the auto-labeling policy [Name] as a template? The label, overwrite setting, All locations and every rule are kept. The mode and named sites or accounts are not.',
      relatedQueryKeys: ['ListAutoSensitivityLabelPolicyTemplates*'],
      condition: (row) => row.Mode !== 'PendingDeletion',
    },
    {
      label: 'Turn on',
      type: 'POST',
      icon: <CippIcons.PlayArrow />,
      url: '/api/ExecAutoSensitivityLabelPolicyMode',
      data: {
        Guid: 'Guid',
        Action: '!TurnOn',
      },
      confirmText: (row) => {
        const rows = Array.isArray(row) ? row : [row]
        const sendsMail = rows.some(
          (entry) => entry?.Exchange && entry.Exchange !== 'Not included'
        )
        if (
          sendsMail &&
          rows.every(
            (entry) =>
              entry.SharePoint === 'Not included' &&
              entry.OneDrive === 'Not included'
          )
        ) {
          return 'Turn on the auto-labeling policy [Name]? Mail that matches its rules gets the label [Label] as it is sent.'
        }
        return `Turn on the auto-labeling policy [Name]? Files that match its rules get the label [Label] from now on.${
          sendsMail ? ' Mail is labelled as it is sent.' : ''
        }`
      },
      relatedQueryKeys: ['ListAutoSensitivityLabelPolicy*'],
      condition: (row) =>
        row.Mode === 'TestWithoutNotifications' &&
        row.SimulationCompleted === true,
      hideBulk: true,
    },
    {
      label: 'Return to simulation',
      type: 'POST',
      icon: <CippIcons.BeakerIcon />,
      url: '/api/ExecAutoSensitivityLabelPolicyMode',
      data: {
        Guid: 'Guid',
        Action: '!Simulation',
      },
      confirmText:
        'Return the auto-labeling policy [Name] to simulation? It stops labelling files and mail; labels already applied stay. A new simulation starts, and the policy can be turned on again once it has finished.',
      relatedQueryKeys: ['ListAutoSensitivityLabelPolicy*'],
      condition: (row) => row.Mode === 'Enable' || row.Mode === 'Disable',
    },
    {
      label: 'Start simulation',
      type: 'POST',
      icon: <CippIcons.RestartAlt />,
      url: '/api/ExecAutoSensitivityLabelPolicyMode',
      data: {
        Guid: 'Guid',
        Action: '!StartSimulation',
      },
      confirmText:
        'Start a new simulation of the auto-labeling policy [Name]? It labels nothing and replaces the results of the last simulation.',
      relatedQueryKeys: ['ListAutoSensitivityLabelPolicy*'],
      condition: (row) => row.Mode === 'TestWithoutNotifications',
    },
    {
      label: 'Turn off',
      type: 'POST',
      icon: <CippIcons.Stop />,
      url: '/api/ExecAutoSensitivityLabelPolicyMode',
      data: {
        Guid: 'Guid',
        Action: '!TurnOff',
      },
      confirmText:
        'Turn off the auto-labeling policy [Name]? It stops labelling files and mail; labels already applied stay.',
      relatedQueryKeys: ['ListAutoSensitivityLabelPolicy*'],
      condition: (row) =>
        row.Mode === 'Enable' || row.Mode === 'TestWithoutNotifications',
    },
    {
      label: 'Delete Policy',
      type: 'POST',
      icon: <CippIcons.Delete />,
      url: '/api/RemoveAutoSensitivityLabelPolicy',
      data: {
        Guid: 'Guid',
      },
      confirmText:
        'Delete the auto-labeling policy [Name] and its rules? Labels already applied stay on files.',
      relatedQueryKeys: ['ListAutoSensitivityLabelPolicy*'],
      condition: (row) => row.Mode !== 'PendingDeletion',
      color: 'danger',
    },
  ]

  const offCanvas = {
    extendedInfoFields: [
      'Name',
      'Comment',
      'Status',
      'Label',
      'Priority',
      'SimulationStatus',
      'SimulationCompleted',
      'LastSimulationCompletionDate',
      'ItemsMatchedInSimulation',
      'Exchange',
      'SharePoint',
      'OneDrive',
      'AdaptiveScopes',
      'SenderFilters',
      'AdministrativeUnits',
      'ReplacesExistingLabels',
      'RuleCount',
      'WhenChangedUTC',
      'Guid',
    ],
    children: (row) => {
      const rules = row.RulesInWords?.join('\n')
      if (!rules) return null
      return (
        <>
          <Typography variant="subtitle2">
            Rules in words <CippCopyToClipBoard text={rules} />
          </Typography>
          <Typography
            variant="body2"
            sx={{ whiteSpace: 'pre-wrap', overflowWrap: 'anywhere' }}
          >
            {rules}
          </Typography>
        </>
      )
    },
    actions: actions,
  }

  const simpleColumns = [
    'Name',
    'Label',
    'Status',
    'SimulationStatus',
    'Exchange',
    'SharePoint',
    'OneDrive',
    'RulesSummary',
  ]

  return (
    <CippTablePage
      title={pageTitle}
      apiUrl={apiUrl}
      queryKey={`ListAutoSensitivityLabelPolicy-${tenantFilter}`}
      actions={actions}
      offCanvas={offCanvas}
      simpleColumns={simpleColumns}
    />
  )
}

Page.getLayout = (page) => (
  <DashboardLayout allTenantsSupport={false}>
    <TabbedLayout tabOptions={tabOptions}>{page}</TabbedLayout>
  </DashboardLayout>
)
export default Page
