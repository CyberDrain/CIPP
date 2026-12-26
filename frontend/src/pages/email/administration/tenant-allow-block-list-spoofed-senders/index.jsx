import { Layout as DashboardLayout } from '../../../../layouts/index'
import { TabbedLayout } from '../../../../layouts/TabbedLayout'
import tabOptions from '../tenant-allow-block-lists/tabOptions.json'
import { CippIcons } from '../../../../utils/icon-registry'
import { CippTablePage } from '../../../../components/CippComponents/CippTablePage.jsx'
import { CippAddSpoofedSenderDrawer } from '../../../../components/CippComponents/CippAddSpoofedSenderDrawer.jsx'
import { useCippReportDB } from '../../../../components/CippComponents/CippReportDBControls'
import { PermissionButton } from '../../../../utils/permissions'
import { usePermissions } from '../../../../hooks/use-permissions'

const writePermissions = ['Exchange.SpamFilter.ReadWrite']

// Names one pair in the confirmation, and tells apart the same pair in two tenants
const namePair = (row) => ({
  ...row,
  Pair: `${row.SpoofedUser} sent by ${row.SendingInfrastructure} (${row.SpoofType}, ${row.Tenant})`,
})

const Page = () => {
  const { checkPermissions } = usePermissions()
  const canWrite = checkPermissions(writePermissions)
  // A pair cached before the sender was stored cannot be named until the next sync
  const canChange = (row) => canWrite && Boolean(row.SpoofedUser)

  const reportDB = useCippReportDB({
    apiUrl: '/api/ListTenantAllowBlockListSpoofItems',
    queryKey: 'ListTenantAllowBlockListSpoofItems',
    cacheName: 'ExoTenantAllowBlockListSpoofItems',
    syncTitle: 'Sync Spoofed Senders',
    allowToggle: true,
    // Live by default, like the other allow and block entries
    defaultCached: false,
    allowAllTenantSync: true,
    serverPagination: true,
  })

  const pairData = {
    Identity: 'Identity',
    SpoofedUser: 'SpoofedUser',
    SendingInfrastructure: 'SendingInfrastructure',
  }

  const setAction = (action, confirmText, icon) => ({
    label: `Set to ${action.toLowerCase()}`,
    type: 'POST',
    url: '/api/EditTenantAllowBlockListSpoofItem',
    data: { ...pairData, Action: `!${action}` },
    confirmText,
    icon,
    condition: (row) => canChange(row) && row.Action !== action,
    relatedQueryKeys: ['ListTenantAllowBlockListSpoofItems*'],
  })

  const actions = [
    setAction(
      'Allow',
      'Allow [Pair]? An allow pair delivers mail that Microsoft judged to be forged.',
      <CippIcons.CheckCircle />
    ),
    setAction('Block', 'Block [Pair]?', <CippIcons.Block />),
    {
      label: 'Remove',
      type: 'POST',
      url: '/api/RemoveTenantAllowBlockListSpoofItem',
      data: pairData,
      confirmText: 'Remove [Pair]?',
      color: 'danger',
      icon: <CippIcons.Delete />,
      condition: canChange,
      relatedQueryKeys: ['ListTenantAllowBlockListSpoofItems*'],
    },
  ]

  const simpleColumns = [
    ...reportDB.cacheColumns.filter((c) => c === 'Tenant'),
    'SpoofedUser',
    'SendingInfrastructure',
    'SpoofType',
    'Action',
    ...reportDB.cacheColumns.filter((c) => c !== 'Tenant'),
  ]

  return (
    <>
      <CippTablePage
        title="Spoofed Senders"
        apiUrl={reportDB.resolvedApiUrl}
        apiData={reportDB.resolvedApiData}
        apiDataKey={reportDB.apiDataKey}
        queryKey={reportDB.resolvedQueryKey}
        dataMap={namePair}
        actions={actions}
        simpleColumns={simpleColumns}
        cardButton={
          <CippAddSpoofedSenderDrawer
            requiredPermissions={writePermissions}
            PermissionButton={PermissionButton}
          />
        }
        dataSourceControls={reportDB.controls}
      />
      {reportDB.syncDialog}
    </>
  )
}

Page.getLayout = (page) => (
  <DashboardLayout tenantGroupSupport={true} allTenantsSupport={true}>
    <TabbedLayout tabOptions={tabOptions}>{page}</TabbedLayout>
  </DashboardLayout>
)

export default Page
