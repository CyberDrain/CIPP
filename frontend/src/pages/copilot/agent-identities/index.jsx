import { Alert, Card, CardContent, Chip, Skeleton, Stack, Typography } from '@mui/material'
import { Layout as DashboardLayout } from '../../../layouts/index'
import { TabbedLayout } from '../../../layouts/TabbedLayout'
import tabOptions from './tabOptions.json'
import { CippTablePage } from '../../../components/CippComponents/CippTablePage.jsx'
import { ApiGetCall } from '../../../api/ApiCall'
import { useSettings } from '../../../hooks/use-settings'
import { usePermissions } from '../../../hooks/use-permissions.js'
import { CippIcons } from '../../../utils/icon-registry'
import { getCippError } from '../../../utils/get-cipp-error'

const title = 'Agent Identities'

// One line per agent lifecycle policy, so admins can see what will disable their agents.
const LifecyclePolicies = ({ tenant }) => {
  const policies = ApiGetCall({
    url: '/api/ListAgentLifecyclePolicies',
    data: { tenantFilter: tenant },
    queryKey: `ListAgentLifecyclePolicies-${tenant}`,
    waiting: !!tenant && tenant !== 'AllTenants',
  })

  if (!tenant || tenant === 'AllTenants') return null
  if (policies.isFetching) return <Skeleton variant="rounded" height={72} />
  if (policies.isError)
    return <Alert severity="warning">{getCippError(policies.error)}</Alert>

  const list = Array.isArray(policies.data?.Results) ? policies.data.Results : []
  if (list.length === 0)
    return <Alert severity="info">No agent lifecycle policies in this tenant. Agents are not disabled automatically.</Alert>

  return (
    <Card variant="outlined">
      <CardContent>
        <Typography variant="h6" sx={{ mb: 1 }}>
          Agent lifecycle policies
        </Typography>
        <Stack spacing={1}>
          {list.map((policy) => (
            <Stack key={policy.id} direction="row" spacing={1} alignItems="center" flexWrap="wrap" useFlexGap>
              <Typography variant="subtitle2">{policy.displayName}</Typography>
              <Chip size="small" color={policy.isEnabled ? 'success' : 'default'} label={policy.isEnabled ? 'On' : 'Off'} />
              {policy.isSystemDefault && <Chip size="small" variant="outlined" label="Microsoft default" />}
              <Typography variant="body2" color="text.secondary">
                {[
                  ...(policy.rules ?? []),
                  policy.gracePeriodInDays ? `${policy.gracePeriodInDays} day grace` : null,
                  policy.enforcementAction,
                  policy.notifyAfterDays?.length ? `notify after ${policy.notifyAfterDays.join(', ')} days` : null,
                ]
                  .filter(Boolean)
                  .join(' · ')}
              </Typography>
            </Stack>
          ))}
        </Stack>
      </CardContent>
    </Card>
  )
}

const Page = () => {
  const tenant = useSettings().currentTenant
  const { checkPermissions } = usePermissions()
  const queryKey = `ListAgentIdentities-${tenant}`

  const agentAction = (Action, label, icon, confirmText, condition) => ({
    label,
    type: 'POST',
    icon,
    url: '/api/ExecAgentIdentity',
    data: { Id: 'id', displayName: 'displayName', Action: `!${Action}` },
    confirmText,
    multiPost: false,
    relatedQueryKeys: [queryKey],
    condition,
  })

  const actions = checkPermissions(['Tenant.AI.ReadWrite'])
    ? [
        agentAction(
          'Disable',
          'Disable Agent',
          <CippIcons.Block />,
          "Disable agent identity '[displayName]'? It can no longer get tokens until it is enabled again.",
          (row) => row.accountEnabled === true
        ),
        agentAction(
          'Enable',
          'Enable Agent',
          <CippIcons.CheckCircle />,
          "Enable agent identity '[displayName]'?",
          (row) => row.accountEnabled === false
        ),
        {
          ...agentAction(
            'AddSponsors',
            'Assign Sponsors',
            <CippIcons.PersonAdd />,
            "Assign sponsors to '[displayName]'. Sponsors are accountable for the agent and get its lifecycle notices."
          ),
          fields: [
            {
              type: 'autoComplete',
              name: 'SponsorIds',
              label: 'Users or groups',
              multiple: true,
              creatable: false,
              api: {
                url: '/api/ListUsersAndGroups',
                dataKey: 'Results',
                valueField: 'id',
                labelField: 'displayName',
                descriptionField: 'userPrincipalName',
              },
              validators: {
                validate: (value) => (Array.isArray(value) && value.length > 0) || 'Select at least one sponsor',
              },
            },
            { type: 'switch', name: 'ReplaceSponsors', label: 'Replace existing sponsors' },
          ],
          allowResubmit: true,
        },
        agentAction(
          'Attest',
          'Attest Agent',
          <CippIcons.VerifiedUser />,
          "Attest that '[displayName]' is still needed? This resets its attestation clock under the lifecycle policy."
        ),
      ]
    : []

  const filters = [
    { filterName: 'Disabled', value: [{ id: 'status', value: 'Disabled' }], type: 'column' },
    { filterName: 'No sponsor', value: [{ id: 'sponsors', value: 'No sponsor' }], type: 'column' },
    { filterName: 'Non-compliant', value: [{ id: 'complianceState', value: 'Non-compliant' }], type: 'column' },
    { filterName: 'Never attested', value: [{ id: 'attestation', value: 'Never attested' }], type: 'column' },
    { filterName: 'Idle 60+ days', value: [{ id: 'activity', value: 'Idle 60+ days' }], type: 'column' },
  ]

  return (
    <CippTablePage
      title={title}
      apiUrl="/api/ListAgentIdentities"
      apiDataKey="Results"
      queryKey={queryKey}
      tableFilter={<LifecyclePolicies tenant={tenant} />}
      simpleColumns={[
        'displayName',
        'status',
        'blueprint',
        'sponsors',
        'owners',
        'lastSignInDateTime',
        'daysInactive',
        'activity',
        'complianceState',
        'lastAttestationDateTime',
        'governingPolicy',
        'createdDateTime',
      ]}
      filters={filters}
      actions={actions}
      offCanvas={{
        extendedInfoFields: [
          'displayName',
          'id',
          'appId',
          'status',
          'disabledByMicrosoftStatus',
          'blueprint',
          'agentIdentityBlueprintId',
          'createdByAppId',
          'createdDateTime',
          'sponsors',
          'owners',
          'lastSignInDateTime',
          'daysInactive',
          'activity',
          'complianceState',
          'complianceIssues',
          'attestation',
          'lastAttestationDateTime',
          'governingPolicy',
        ],
        actions,
      }}
    />
  )
}

Page.getLayout = (page) => (
  <DashboardLayout>
    <TabbedLayout tabOptions={tabOptions}>{page}</TabbedLayout>
  </DashboardLayout>
)

export default Page
