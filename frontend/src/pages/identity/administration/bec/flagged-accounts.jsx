import { Layout as DashboardLayout } from '../../../../layouts/index'
import { TabbedLayout } from '../../../../layouts/TabbedLayout'
import { CippTablePage } from '../../../../components/CippComponents/CippTablePage.jsx'
import { CippAccountMonitorDetection } from '../../../../components/CippComponents/CippAccountMonitorDetection'
import { CippIcons } from '../../../../utils/icon-registry'
import { useSettings } from '../../../../hooks/use-settings'
import tabOptions from './tabOptions'

// New findings arrive every minute, so skip the response cache when listing them.
const liveReadData = { InvalidateCIPPCache: true }

const Page = () => {
  const tenant = useSettings().currentTenant

  const actions = [
    {
      label: 'Open BEC case',
      icon: <CippIcons.Visibility />,
      link: '/identity/administration/bec/case?userId=[UserId]&caseId=[CaseId]&tenantFilter=[Tenant]',
      multiPost: false,
      condition: (row) => !!row.CaseId,
    },
    {
      label: 'Start BEC investigation',
      icon: <CippIcons.TravelExplore />,
      link: '/identity/administration/bec/case?userId=[UserId]&tenantFilter=[Tenant]&start=true',
      multiPost: false,
      condition: (row) => !row.CaseId && !!row.UserId,
    },
  ]

  return (
    <CippTablePage
      title="Flagged Accounts"
      apiUrl="/api/ListAccountMonitorDetections"
      apiData={liveReadData}
      queryKey={`ListAccountMonitorDetections-${tenant}`}
      actions={actions}
      simpleColumns={[
        'Tenant',
        'UserPrincipalName',
        'Level',
        'Score',
        'FirstFlagged',
        'LastFlagged',
        'CaseId',
        'Remediated',
      ]}
      offCanvasOnRowClick={true}
      offCanvas={{
        size: 'xl',
        title: 'Flagged account',
        children: (row) => <CippAccountMonitorDetection row={row} />,
        actions: actions,
      }}
      filters={[
        {
          filterName: 'Critical level',
          value: [{ id: 'Level', value: 'Critical' }],
          type: 'column',
        },
        {
          filterName: 'High level',
          value: [{ id: 'Level', value: 'High' }],
          type: 'column',
        },
        {
          filterName: 'Remediated automatically',
          value: [{ id: 'Remediated', value: 'Yes' }],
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
