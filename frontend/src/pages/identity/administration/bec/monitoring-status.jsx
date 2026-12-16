import { Layout as DashboardLayout } from '../../../../layouts/index'
import { TabbedLayout } from '../../../../layouts/TabbedLayout'
import { CippTablePage } from '../../../../components/CippComponents/CippTablePage.jsx'
import { CippIcons } from '../../../../utils/icon-registry'
import { useSettings } from '../../../../hooks/use-settings'
import tabOptions from './tabOptions'

// The status changes every minute, so skip the response cache when listing it.
const liveReadData = { InvalidateCIPPCache: true }

const Page = () => {
  const tenant = useSettings().currentTenant
  const queryKey = `ListAccountMonitorStatus-${tenant}`

  const actions = [
    {
      label: 'Pause monitoring',
      type: 'POST',
      icon: <CippIcons.Pause />,
      url: '/api/ExecAccountMonitorCollection',
      data: { tenantFilter: 'Tenant', Action: '!Pause' },
      confirmText:
        'Pause monitoring for [Tenant]? Accounts in this tenant are not checked until you resume it.',
      relatedQueryKeys: queryKey,
      multiPost: false,
      condition: (row) => row.Status !== 'Paused',
    },
    {
      label: 'Resume monitoring',
      type: 'POST',
      icon: <CippIcons.PlayArrow />,
      url: '/api/ExecAccountMonitorCollection',
      data: { tenantFilter: 'Tenant', Action: '!Resume' },
      confirmText: 'Resume monitoring for [Tenant]?',
      relatedQueryKeys: queryKey,
      multiPost: false,
      condition: (row) =>
        ['Paused', 'Failed', 'Disabled due to errors'].includes(row.Status),
    },
  ]

  const columns = [
    'Tenant',
    'Logs',
    'Status',
    'LastCollected',
    'LastActivity',
    'Error',
  ]

  return (
    <CippTablePage
      title="Monitoring Status"
      apiUrl="/api/ListAccountMonitorStatus"
      apiData={liveReadData}
      queryKey={queryKey}
      actions={actions}
      simpleColumns={columns}
      offCanvasOnRowClick={true}
      offCanvas={{ extendedInfoFields: columns, actions: actions }}
      filters={[
        {
          filterName: 'Failed',
          value: [{ id: 'Status', value: 'Failed', filterFn: 'equals' }],
          type: 'column',
        },
        {
          filterName: 'Disabled due to errors',
          value: [
            {
              id: 'Status',
              value: 'Disabled due to errors',
              filterFn: 'equals',
            },
          ],
          type: 'column',
        },
        {
          filterName: 'Behind',
          value: [{ id: 'Status', value: 'Behind', filterFn: 'equals' }],
          type: 'column',
        },
        {
          filterName: 'Paused',
          value: [{ id: 'Status', value: 'Paused', filterFn: 'equals' }],
          type: 'column',
        },
      ]}
    />
  )
}

Page.getLayout = (page) => (
  <DashboardLayout allTenantsSupport={true}>
    <TabbedLayout tabOptions={tabOptions}>{page}</TabbedLayout>
  </DashboardLayout>
)

export default Page
