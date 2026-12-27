import { Layout as DashboardLayout } from '../../../layouts/index'
import { TabbedLayout } from '../../../layouts/TabbedLayout'
import tabOptions from './tabOptions.json'
import { CippTablePage } from '../../../components/CippComponents/CippTablePage.jsx'
import { CippAgentBlueprintTemplateDrawer } from '../../../components/CippComponents/CippAgentBlueprintTemplateDrawer'
import { useCippReportDB } from '../../../components/CippComponents/CippReportDBControls'
import { usePermissions } from '../../../hooks/use-permissions.js'
import { CippIcons } from '../../../utils/icon-registry'

const Page = () => {
  const { checkPermissions } = usePermissions()
  const canWriteApplication = checkPermissions(['Tenant.Application.ReadWrite'])
  const canWriteTemplates = checkPermissions([
    'Tenant.ApplicationTemplates.ReadWrite',
  ])

  const reportDB = useCippReportDB({
    apiUrl: '/api/ListAgentBlueprints',
    queryKey: 'ListAgentBlueprints',
    cacheName: 'AgentBlueprints',
    syncTitle: 'Sync Agent Blueprints',
    defaultCached: false,
    allowAllTenantSync: true,
  })

  const setEnabled = (enabled, label, icon, confirmText) => ({
    label,
    type: 'POST',
    icon,
    url: '/api/ExecApplication',
    data: {
      Id: 'principalId',
      Type: 'servicePrincipals',
      Action: 'Update',
      Payload: { accountEnabled: enabled },
    },
    confirmText,
    multiPost: false,
    relatedQueryKeys: ['ListAgentBlueprints*'],
    condition: (row) => canWriteApplication && row.accountEnabled === !enabled,
  })

  const actions = [
    {
      label: 'Manage Secrets and Certificates',
      icon: <CippIcons.Key />,
      link: '/tenant/administration/applications/app-registration?appId=[appId]&tenantFilter=[Tenant]',
      condition: (row) => row.registeredHere === true,
    },
    setEnabled(
      false,
      'Disable Blueprint',
      <CippIcons.Block />,
      "Disable blueprint '[displayName]'? Its [agentCount] agent(s) can no longer sign in until it is enabled again."
    ),
    setEnabled(
      true,
      'Enable Blueprint',
      <CippIcons.CheckCircle />,
      "Enable blueprint '[displayName]'? Its agents can sign in again."
    ),
    {
      label: 'Create Template from Blueprint',
      icon: <CippIcons.Book />,
      multiPost: false,
      hideBulk: true,
      condition: (row) => canWriteTemplates && row.registeredHere === true,
      customComponent: (row, { drawerVisible, setDrawerVisible }) => (
        <CippAgentBlueprintTemplateDrawer
          rowAction
          blueprint={row}
          drawerVisible={drawerVisible}
          setDrawerVisible={setDrawerVisible}
        />
      ),
    },
  ]

  const filters = [
    ['No sponsor', 'sponsors', 'No sponsor'],
    ['From another tenant', 'registeredHere', 'No'],
    ['Disabled', 'status', 'Disabled'],
    ['Expired credentials', 'credentialStatus', 'Expired'],
    [
      'Credentials expiring within 30 days',
      'credentialStatus',
      'Expires within 30 days',
    ],
    ['High impact permissions', 'permissionRisk', 'High impact'],
  ].map(([filterName, id, value]) => ({
    filterName,
    value: [{ id, value }],
    type: 'column',
  }))

  return (
    <>
      <CippTablePage
        title="Agent Blueprints"
        apiUrl={reportDB.resolvedApiUrl}
        queryKey={reportDB.resolvedQueryKey}
        actions={actions}
        filters={filters}
        simpleColumns={[
          ...reportDB.cacheColumns.filter((column) => column === 'Tenant'),
          'displayName',
          'status',
          'publishedBy',
          'agentCount',
          'sponsors',
          'credentialStatus',
          'credentialEndDateTime',
          'permissionRisk',
          'lastSignInDateTime',
          ...reportDB.cacheColumns.filter((column) => column !== 'Tenant'),
        ]}
        offCanvas={{
          extendedInfoFields: [
            'displayName',
            'description',
            'appId',
            'status',
            'publishedBy',
            'sponsors',
            'owners',
            'createdDateTime',
            'lastSignInDateTime',
            'agents',
            'permissions',
            'inheritablePermissions',
            'passwordCredentials',
            'keyCredentials',
            'federatedCredentials',
          ],
          actions,
        }}
        dataSourceControls={reportDB.controls}
      />
      {reportDB.syncDialog}
    </>
  )
}

Page.getLayout = (page) => (
  <DashboardLayout allTenantsSupport={true} tenantGroupSupport={true}>
    <TabbedLayout tabOptions={tabOptions}>{page}</TabbedLayout>
  </DashboardLayout>
)

export default Page
