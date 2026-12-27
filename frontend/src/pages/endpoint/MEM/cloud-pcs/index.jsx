import { Layout as DashboardLayout } from '../../../../layouts/index'
import { CippTablePage } from '../../../../components/CippComponents/CippTablePage.jsx'
import { getCloudPcActions } from '../../../../components/CippComponents/CippCloudPcActions.jsx'
import { useSettings } from '../../../../hooks/use-settings'

const Page = () => {
  const tenantFilter = useSettings().currentTenant
  const actions = getCloudPcActions({ tenantFilter })

  const filters = [
    {
      filterName: 'Provisioned',
      value: [{ id: 'status', value: 'provisioned', filterFn: 'equals' }],
      type: 'column',
    },
    {
      filterName: 'In grace period',
      value: [{ id: 'status', value: 'inGracePeriod', filterFn: 'equals' }],
      type: 'column',
    },
    {
      filterName: 'Failed',
      value: [{ id: 'status', value: 'failed', filterFn: 'equals' }],
      type: 'column',
    },
  ]

  return (
    <CippTablePage
      title="Windows 365"
      apiUrl="/api/ListCloudPCs"
      apiDataKey="Results"
      queryKey={`CloudPCs-${tenantFilter}`}
      actions={actions}
      offCanvas={{
        extendedInfoFields: [
          'displayName',
          'userPrincipalName',
          'status',
          'servicePlanName',
          'managedDeviceName',
        ],
        actions,
      }}
      simpleColumns={[
        'displayName',
        'userPrincipalName',
        'status',
        'servicePlanName',
        'provisioningPolicyName',
        'imageDisplayName',
        'managedDeviceName',
        'connectivityResult.status',
        'lastRemoteActionResult.actionName',
        'lastRemoteActionResult.actionState',
        'diskEncryptionState',
        'gracePeriodEndDateTime',
        'lastModifiedDateTime',
      ]}
      filters={filters}
    />
  )
}

Page.getLayout = (page) => (
  <DashboardLayout tenantGroupSupport={true}>{page}</DashboardLayout>
)

export default Page
