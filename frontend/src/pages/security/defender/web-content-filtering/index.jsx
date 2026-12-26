import { Alert } from '@mui/material'
import { Layout as DashboardLayout } from '../../../../layouts/index'
import { CippTablePage } from '../../../../components/CippComponents/CippTablePage.jsx'
import { useCippReportDB } from '../../../../components/CippComponents/CippReportDBControls'
import { usePermissions } from '../../../../hooks/use-permissions'
import { useSettings } from '../../../../hooks/use-settings'
import { CippIcons } from '../../../../utils/icon-registry'
import { isMultiTenant } from '../../../../utils/tenant-selection'

const Page = () => {
  const tenant = useSettings().currentTenant
  const { checkPermissions } = usePermissions()
  const canWrite = checkPermissions(['Security.Defender.ReadWrite'])

  const reportDB = useCippReportDB({
    apiUrl: '/api/ListDefenderWebFiltering',
    queryKey: 'ListDefenderWebFiltering',
    cacheName: 'DefenderWebFiltering',
    syncTitle: 'Sync Defender Web Content Filtering',
    allowToggle: true,
    defaultCached: false,
    allowAllTenantSync: true,
    serverPagination: true,
  })

  const actions = [
    {
      label: 'Remove',
      type: 'POST',
      url: '/api/RemoveDefenderWebFilteringPolicy',
      data: { PolicyName: 'policyName' },
      icon: <CippIcons.Delete />,
      color: 'danger',
      confirmText:
        'Remove the Defender web content filtering policy [policyName] from [Tenant]? Its categories are no longer blocked. A baseline that still assigns the CIPP policy creates it again.',
      relatedQueryKeys: ['ListDefenderWebFiltering*'],
      condition: (row) =>
        canWrite &&
        Boolean(row?.policyName && row?.Tenant) &&
        !isMultiTenant(row.Tenant) &&
        (isMultiTenant(tenant) || row.Tenant === tenant),
    },
  ]

  return (
    <>
      <CippTablePage
        title="Defender Web Content Filtering"
        apiUrl={reportDB.resolvedApiUrl}
        apiData={reportDB.resolvedApiData}
        apiDataKey={reportDB.apiDataKey}
        queryKey={reportDB.resolvedQueryKey}
        dataSourceControls={reportDB.controls}
        actions={actions}
        tableFilter={
          <Alert severity="info">
            A policy only works on a device when Web content filtering is on in
            the Defender portal (it is on by default in Defender for Business),
            SmartScreen is on for Edge and network protection is in block mode
            for other browsers (the Defender Antivirus baseline sets it). With a
            third-party antivirus only Edge is filtered. Devices can take up to
            two hours to follow a change. All Tenants and tenant groups show the
            tenants whose policies CIPP has collected: select Sync to collect
            them.
          </Alert>
        }
        offCanvas={{
          extendedInfoFields: [
            'policyName',
            'blockedCategories',
            'auditedCategories',
            'scope',
            'createdBy',
            'lastUpdateTime',
            'managedByBaseline',
          ],
        }}
        simpleColumns={[
          ...reportDB.cacheColumns.filter((c) => c === 'Tenant'),
          'policyName',
          'blockedCategories',
          'auditedCategories',
          'scope',
          'createdBy',
          'lastUpdateTime',
          'managedByBaseline',
          ...reportDB.cacheColumns.filter((c) => c !== 'Tenant'),
        ]}
      />
      {reportDB.syncDialog}
    </>
  )
}

Page.getLayout = (page) => (
  <DashboardLayout tenantGroupSupport={true} allTenantsSupport={true}>
    {page}
  </DashboardLayout>
)

export default Page
