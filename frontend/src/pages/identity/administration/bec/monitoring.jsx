import { useState } from 'react'
import NextLink from 'next/link'
import { Button } from '@mui/material'
import { Layout as DashboardLayout } from '../../../../layouts/index'
import { TabbedLayout } from '../../../../layouts/TabbedLayout'
import { CippTablePage } from '../../../../components/CippComponents/CippTablePage.jsx'
import { CippAccountMonitorSettingsDrawer } from '../../../../components/CippComponents/CippAccountMonitorSettingsDrawer'
import { CippOffCanvas } from '../../../../components/CippComponents/CippOffCanvas'
import { CippDataTable } from '../../../../components/CippTable/CippDataTable'
import { ApiGetCall } from '../../../../api/ApiCall'
import { CippIcons } from '../../../../utils/icon-registry'
import { useSettings } from '../../../../hooks/use-settings'
import tabOptions from './tabOptions'

// The status changes every minute, so skip the response cache when listing it.
const liveReadData = { InvalidateCIPPCache: true }

const AddTenantButton = ({ relatedQueryKeys }) => {
  const [visible, setVisible] = useState(false)
  return (
    <>
      <Button
        variant="contained"
        startIcon={<CippIcons.Add />}
        onClick={() => setVisible(true)}
      >
        Add tenant
      </Button>
      <CippAccountMonitorSettingsDrawer
        visible={visible}
        onClose={() => setVisible(false)}
        relatedQueryKeys={relatedQueryKeys}
      />
    </>
  )
}

// Every address each account of the tenant is known to sign in from. Opened from the row's
// "View known sign-in locations" action.
const KnownLocationsDrawer = ({ row, drawerVisible, setDrawerVisible }) => {
  const locations = ApiGetCall({
    url: '/api/ListAccountMonitorKnownLocations',
    data: { tenantFilter: row?.Tenant, InvalidateCIPPCache: true },
    queryKey: `ListAccountMonitorKnownLocations-${row?.Tenant}`,
    waiting: drawerVisible,
  })
  return (
    <CippOffCanvas
      title={`Known sign-in locations for ${row?.Tenant}`}
      size="xl"
      visible={drawerVisible}
      onClose={() => setDrawerVisible(false)}
    >
      <CippDataTable
        noCard={true}
        title="Known sign-in locations"
        data={Array.isArray(locations.data) ? locations.data : []}
        isFetching={locations.isFetching}
        simpleColumns={[
          'UserPrincipalName',
          'Address',
          'Country',
          'Network',
          'FirstSeen',
          'LastSeen',
          'SignIns',
        ]}
      />
    </CippOffCanvas>
  )
}

const Page = () => {
  const tenant = useSettings().currentTenant
  const queryKey = `ListAccountMonitorStatus-${tenant}`
  const failing = ['Failed', 'Disabled due to errors']
  const monitoredTenant = (row) =>
    row.Type === 'Tenant' && row.Source !== 'Conflict'

  const collection = (action) => ({
    type: 'POST',
    url: '/api/ExecAccountMonitorCollection',
    data: {
      tenantFilter: 'Tenant',
      Action: `!${action}`,
      Type: 'Type',
      EntryId: 'EntryId',
    },
    relatedQueryKeys: queryKey,
    multiPost: false,
  })

  const actions = [
    {
      label: 'Edit settings',
      icon: <CippIcons.Edit />,
      multiPost: false,
      condition: (row) => row.Type !== 'Tenant' || row.Source === 'Tenant',
      customComponent: (row, { drawerVisible, setDrawerVisible }) => (
        <CippAccountMonitorSettingsDrawer
          row={row}
          visible={drawerVisible}
          onClose={() => setDrawerVisible(false)}
          relatedQueryKeys={queryKey}
        />
      ),
    },
    {
      label: 'Customise for this tenant',
      icon: <CippIcons.Tune />,
      multiPost: false,
      condition: (row) => row.Type === 'Tenant' && row.Source !== 'Tenant',
      customComponent: (row, { drawerVisible, setDrawerVisible }) => (
        <CippAccountMonitorSettingsDrawer
          row={row}
          customise={true}
          visible={drawerVisible}
          onClose={() => setDrawerVisible(false)}
          relatedQueryKeys={queryKey}
        />
      ),
    },
    {
      label: 'View learning status',
      icon: <CippIcons.FactCheck />,
      multiPost: false,
      condition: monitoredTenant,
      customComponent: (row, { drawerVisible, setDrawerVisible }) => (
        <CippOffCanvas
          title={`Learning status for ${row.Tenant}`}
          visible={drawerVisible}
          onClose={() => setDrawerVisible(false)}
          extendedData={row}
          extendedInfoFields={[
            'Learning',
            'LearningStarted',
            'LearningCompleted',
            'LearnedAccounts',
            'LearningError',
          ]}
        />
      ),
    },
    {
      label: 'View known sign-in locations',
      icon: <CippIcons.TravelExplore />,
      multiPost: false,
      condition: monitoredTenant,
      customComponent: (row, { drawerVisible, setDrawerVisible }) => (
        <KnownLocationsDrawer
          row={row}
          drawerVisible={drawerVisible}
          setDrawerVisible={setDrawerVisible}
        />
      ),
    },
    {
      ...collection('ResetLearning'),
      label: 'Reset learning',
      icon: <CippIcons.History />,
      confirmText:
        'Reset learning for [Name]? CIPP forgets where every account in this tenant normally signs in from and learns it again from the last 30 days.',
      condition: monitoredTenant,
    },
    {
      ...collection('Pause'),
      label: 'Pause',
      icon: <CippIcons.Pause />,
      confirmText:
        'Pause monitoring for [Name]? No logs are collected and no accounts are checked until you resume it.',
      condition: (row) =>
        row.Type === 'Tenant'
          ? !row.TenantPaused && row.Source !== 'Conflict'
          : row.Health !== 'Paused',
    },
    {
      ...collection('Resume'),
      label: 'Resume',
      icon: <CippIcons.PlayArrow />,
      confirmText: 'Resume monitoring for [Name]?',
      condition: (row) =>
        row.Type === 'Tenant'
          ? row.TenantPaused ||
            failing.includes(row.ActiveDirectory) ||
            failing.includes(row.Exchange)
          : row.Health === 'Paused',
    },
    {
      label: 'Remove',
      type: 'POST',
      icon: <CippIcons.Delete />,
      url: '/api/ExecAccountMonitorSettings',
      data: { Action: '!Remove', EntryId: 'EntryId' },
      confirmText:
        "Remove [Name]'s own settings? The tenant goes back to the settings of its tenant group or All Tenants. If neither covers it, it is no longer monitored.",
      relatedQueryKeys: queryKey,
      multiPost: false,
      condition: (row) => row.Type === 'Tenant' && row.Source === 'Tenant',
    },
  ]

  return (
    <CippTablePage
      title="Automated Monitoring"
      apiUrl="/api/ListAccountMonitorStatus"
      apiData={liveReadData}
      queryKey={queryKey}
      actions={actions}
      cardButton={[
        <Button
          key="defaults"
          component={NextLink}
          href="/cipp/settings/bec-remediation"
          startIcon={<CippIcons.Settings />}
        >
          BEC Remediation Defaults
        </Button>,
        <AddTenantButton key="add" relatedQueryKeys={queryKey} />,
      ]}
      simpleColumns={[
        'Name',
        'Health',
        'ActiveDirectory',
        'Exchange',
        'Learning',
        'LastCollected',
      ]}
      offCanvasOnRowClick={true}
      offCanvas={{
        extendedInfoFields: [
          'Name',
          'Health',
          'Conflict',
          'ActiveDirectory',
          'ActiveDirectoryError',
          'Exchange',
          'ExchangeError',
          'Learning',
          'LastCollected',
          'LastActivity',
          'CaseLevel',
          'RemediateLevel',
          'ProtectedAccounts',
          'IgnoredAccounts',
          'AlertDestinations',
          'AlertOnAnyFlag',
          'AlertWhenBehind',
          'RulesSwitchedOff',
        ],
        actions: actions.filter(
          (action) => typeof action.customComponent !== 'function'
        ),
      }}
      filters={[
        {
          filterName: 'Paused',
          value: [{ id: 'Health', value: 'Paused', filterFn: 'equals' }],
          type: 'column',
        },
        {
          filterName: 'Conflict',
          value: [{ id: 'Health', value: 'Conflict', filterFn: 'equals' }],
          type: 'column',
        },
        {
          filterName: 'Still learning',
          value: [{ id: 'Learning', value: 'Learning', filterFn: 'equals' }],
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
