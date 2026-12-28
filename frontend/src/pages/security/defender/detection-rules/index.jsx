import { Alert } from '@mui/material'
import { Layout as DashboardLayout } from '../../../../layouts/index'
import { TabbedLayout } from '../../../../layouts/TabbedLayout'
import tabOptions from './tabOptions.json'
import { CippTablePage } from '../../../../components/CippComponents/CippTablePage.jsx'
import { CippCodeBlock } from '../../../../components/CippComponents/CippCodeBlock'
import { useCippReportDB } from '../../../../components/CippComponents/CippReportDBControls'
import { usePermissions } from '../../../../hooks/use-permissions'
import { useSettings } from '../../../../hooks/use-settings'
import { CippIcons } from '../../../../utils/icon-registry'
import { isMultiTenant } from '../../../../utils/tenant-selection'

const BATCH_SIZE = 100

const Page = () => {
  const tenant = useSettings().currentTenant
  const { checkPermissions } = usePermissions()
  const canWrite = checkPermissions(['Security.Defender.ReadWrite'])

  const reportDB = useCippReportDB({
    apiUrl: '/api/ListDefenderDetectionRules',
    queryKey: 'ListDefenderDetectionRules',
    cacheName: 'DefenderDetectionRules',
    syncTitle: 'Sync Custom Detections',
    allowToggle: true,
    defaultCached: false,
    allowAllTenantSync: true,
    serverPagination: true,
  })

  const hasTarget = (row) =>
    Boolean(row?.id && row?.Tenant) &&
    !isMultiTenant(row.Tenant) &&
    (isMultiTenant(tenant) || row.Tenant === tenant)

  const ruleBatches = (row, data) => {
    const rulesByTenant = new Map()
    for (const item of (Array.isArray(row) ? row : [row]).filter(hasTarget)) {
      if (!rulesByTenant.has(item.Tenant))
        rulesByTenant.set(item.Tenant, new Map())
      rulesByTenant.get(item.Tenant).set(String(item.id), item.displayName)
    }
    const batches = []
    for (const [rowTenant, rules] of rulesByTenant) {
      const list = [...rules].map(([id, name]) => ({ id, name }))
      for (let start = 0; start < list.length; start += BATCH_SIZE) {
        batches.push({
          tenantFilter: rowTenant,
          Rules: list.slice(start, start + BATCH_SIZE),
          ...data,
        })
      }
    }
    return batches
  }

  const actions = [
    {
      label: 'Save as template',
      type: 'POST',
      url: '/api/AddDefenderDetectionRuleTemplate',
      icon: <CippIcons.Add />,
      confirmText:
        'Save [displayName] from [Tenant] as a template? Automatic actions and device scope are left out, and the rule in [Tenant] stays as it is.',
      customDataformatter: (row) =>
        (Array.isArray(row) ? row.filter(hasTarget) : [row]).map((item) => ({
          tenantFilter: item.Tenant,
          ruleId: String(item.id),
        })),
      relatedQueryKeys: ['ListDefenderDetectionRuleTemplates*'],
      condition: (row) => canWrite && hasTarget(row),
    },
    {
      label: 'Switch on',
      type: 'POST',
      url: '/api/ExecDefenderDetectionRule',
      icon: <CippIcons.ToggleOn />,
      confirmText:
        'Switch on [displayName] in [Tenant]? Rules run straight away when switched on, with any automatic actions they have.',
      customDataformatter: (row) => ruleBatches(row, { Status: 'enabled' }),
      relatedQueryKeys: ['ListDefenderDetectionRules*'],
      condition: (row) =>
        canWrite && hasTarget(row) && row.status !== 'enabled',
      bulkFilterEligible: true,
    },
    {
      label: 'Switch off',
      type: 'POST',
      url: '/api/ExecDefenderDetectionRule',
      icon: <CippIcons.ToggleOff />,
      confirmText:
        'Switch off [displayName] in [Tenant]? No alerts are raised while switched off.',
      customDataformatter: (row) => ruleBatches(row, { Status: 'disabled' }),
      relatedQueryKeys: ['ListDefenderDetectionRules*'],
      condition: (row) =>
        canWrite && hasTarget(row) && row.status !== 'disabled',
      bulkFilterEligible: true,
    },
    {
      label: 'Remove',
      type: 'POST',
      url: '/api/RemoveDefenderDetectionRule',
      icon: <CippIcons.Delete />,
      color: 'danger',
      confirmText:
        'Remove [displayName] from [Tenant]? Microsoft keeps the alerts already raised. Removing cannot be undone.',
      customDataformatter: (row) => ruleBatches(row),
      relatedQueryKeys: ['ListDefenderDetectionRules*'],
      condition: (row) => canWrite && hasTarget(row),
    },
  ]

  return (
    <>
      <CippTablePage
        title="Custom Detections"
        apiUrl={reportDB.resolvedApiUrl}
        apiData={reportDB.resolvedApiData}
        apiDataKey={reportDB.apiDataKey}
        queryKey={reportDB.resolvedQueryKey}
        dataSourceControls={reportDB.controls}
        actions={actions}
        tableFilter={
          <Alert severity="info">
            Alerts from these rules show on the Incidents and Alerts pages. A
            rule only fires when the tenant collects the data it looks at, and
            one that fails on every run still shows as On until Microsoft
            switches it off.
          </Alert>
        }
        offCanvas={{
          size: 'md',
          extendedInfoFields: [
            'displayName',
            'whatItDoes',
            'severity',
            'state',
            'runs',
            'automaticActions',
            'createdBy',
            'createdDateTime',
            'lastModifiedBy',
            'lastModifiedDateTime',
            'id',
          ],
          children: (row) => (
            <CippCodeBlock code={row.queryText ?? ''} language="kusto" />
          ),
        }}
        simpleColumns={[
          ...reportDB.cacheColumns.filter((c) => c === 'Tenant'),
          'displayName',
          'whatItDoes',
          'severity',
          'state',
          'runs',
          'automaticActions',
          'createdBy',
          'createdDateTime',
          ...reportDB.cacheColumns.filter((c) => c !== 'Tenant'),
        ]}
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
