import { useMemo } from 'react'
import { Layout as DashboardLayout } from '../../../layouts/index'
import { TabbedLayout } from '../../../layouts/TabbedLayout'
import { CippIcons } from '../../../utils/icon-registry'
import { CippTablePage } from '../../../components/CippComponents/CippTablePage.jsx'
import { useSettings } from '../../../hooks/use-settings'
import { usePermissions } from '../../../hooks/use-permissions.js'
import tabOptions from './tabOptions'

const Page = () => {
  const tenant = useSettings().currentTenant
  const queryKey = `ListCopilotCreditRequests-${tenant}`
  const { checkPermissions } = usePermissions()
  const canWrite = checkPermissions(['Tenant.AI.ReadWrite'])

  const actions = useMemo(() => {
    if (!canWrite) return []
    const decide = (state, label, icon, confirmText) => ({
      label,
      type: 'POST',
      url: '/api/ExecCopilotCreditRequest',
      icon,
      confirmText,
      multiPost: false,
      condition: (row) => row.state === 'pending',
      relatedQueryKeys: [queryKey],
      customDataformatter: (rows) => ({
        tenantFilter: tenant,
        state,
        requests: (Array.isArray(rows) ? rows : [rows]).map((row) => ({
          id: row.id,
          etag: row.etag,
        })),
      }),
    })
    return [
      decide(
        'approved',
        'Approve',
        <CippIcons.CheckCircle />,
        "Approve [requestedBy]'s request? Their spending policy still sets their limit."
      ),
      decide(
        'rejected',
        'Reject',
        <CippIcons.Cancel />,
        "Reject [requestedBy]'s request?"
      ),
    ]
  }, [tenant, canWrite, queryKey])

  return (
    <CippTablePage
      title="Copilot Credit Requests"
      apiUrl="/api/ListCopilotCreditRequests"
      queryKey={queryKey}
      actions={actions}
      simpleColumns={[
        'requestedBy',
        'serviceId',
        'requestType',
        'state',
        'createdDateTime',
        'decisionBy',
        'expirationDateTime',
      ]}
      filters={[
        {
          filterName: 'Pending',
          value: [{ id: 'state', value: 'pending' }],
          type: 'column',
        },
        {
          filterName: 'Approved',
          value: [{ id: 'state', value: 'approved' }],
          type: 'column',
        },
        {
          filterName: 'Rejected',
          value: [{ id: 'state', value: 'rejected' }],
          type: 'column',
        },
      ]}
    />
  )
}

Page.getLayout = (page) => (
  <DashboardLayout>
    <TabbedLayout tabOptions={tabOptions}>{page}</TabbedLayout>
  </DashboardLayout>
)

export default Page
