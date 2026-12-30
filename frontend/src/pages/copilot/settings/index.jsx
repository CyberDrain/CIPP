import { Alert } from '@mui/material'
import { Layout as DashboardLayout } from '../../../layouts/index'
import { CippIcons } from '../../../utils/icon-registry'
import { CippTablePage } from '../../../components/CippComponents/CippTablePage.jsx'
import { useSettings } from '../../../hooks/use-settings'

// Every AI provider row (anthropicAccess, openAIAccess, spaceXAIAccess, ...) takes the same values
const isProviderAccess = (row) => /Access$/.test(row.settingId ?? '')

// Settings from the admin center's AI provider and flex routing pages, with the values each accepts
const aiProviderOptions = {
  anthropicHosting: [
    { label: 'Models hosted within the EU', value: 'withinEU' },
    {
      label: 'Models hosted within and outside the EU',
      value: 'withinAndOutsideEU',
    },
  ],
  flexRouting: [
    { label: 'Allowed', value: 'allowed' },
    { label: 'Not allowed', value: 'blocked' },
    { label: 'Microsoft default', value: 'default' },
  ],
}

const Page = () => {
  const currentTenant = useSettings().currentTenant
  const queryKey = `ListCopilotSettings-${currentTenant}`

  const actions = [
    {
      label: 'Set Status',
      type: 'POST',
      url: '/api/ExecCopilotSettings',
      icon: <CippIcons.Cog6ToothIcon />,
      data: { settingId: 'settingId' },
      condition: (row) =>
        !isProviderAccess(row) &&
        ![
          'microsoft.copilot.allowwebsearch',
          'microsoft.copilot.imagegeneration',
          ...Object.keys(aiProviderOptions),
        ].includes(row.settingId),
      hideCondition: (row) =>
        isProviderAccess(row) ||
        [
          'microsoft.copilot.allowwebsearch',
          'microsoft.copilot.imagegeneration',
          ...Object.keys(aiProviderOptions),
        ].includes(row.settingId),
      fields: [
        {
          type: 'autoComplete',
          name: 'value',
          label: 'Desired state',
          multiple: false,
          creatable: false,
          options: [
            { label: 'Enabled', value: '1' },
            { label: 'Disabled', value: '0' },
            { label: 'Not configured', value: 'clear' },
          ],
        },
      ],
      confirmText: "Set '[setting]' to the selected state?",
      relatedQueryKeys: [queryKey],
    },
    {
      // Designer image generation inverts the usual toggle: '1' disables, '0' enables.
      label: 'Set Status',
      type: 'POST',
      url: '/api/ExecCopilotSettings',
      icon: <CippIcons.Cog6ToothIcon />,
      data: { settingId: 'settingId' },
      condition: (row) => row.settingId === 'microsoft.copilot.imagegeneration',
      hideCondition: (row) =>
        row.settingId !== 'microsoft.copilot.imagegeneration',
      fields: [
        {
          type: 'autoComplete',
          name: 'value',
          label: 'Desired state',
          multiple: false,
          creatable: false,
          options: [
            { label: 'Enabled', value: '0' },
            { label: 'Disabled', value: '1' },
            { label: 'Not configured', value: 'clear' },
          ],
        },
      ],
      confirmText: "Set '[setting]' to the selected state?",
      relatedQueryKeys: [queryKey],
    },
    {
      // Web search is a three-state policy; its values match the config.office.com options
      label: 'Set Status',
      type: 'POST',
      url: '/api/ExecCopilotSettings',
      icon: <CippIcons.Cog6ToothIcon />,
      data: { settingId: 'settingId' },
      condition: (row) => row.settingId === 'microsoft.copilot.allowwebsearch',
      hideCondition: (row) =>
        row.settingId !== 'microsoft.copilot.allowwebsearch',
      fields: [
        {
          type: 'autoComplete',
          name: 'value',
          label: 'Desired state',
          multiple: false,
          creatable: false,
          options: [
            {
              label:
                'Enabled in Microsoft 365 Copilot and Microsoft 365 Copilot Chat',
              value: '0',
            },
            {
              label:
                'Disabled in Microsoft 365 Copilot and Microsoft 365 Copilot Chat',
              value: '1',
            },
            {
              label:
                'Disabled in Microsoft 365 Copilot Work mode, Enabled in Microsoft 365 Copilot Chat',
              value: '2',
            },
            { label: 'Not configured', value: 'clear' },
          ],
        },
      ],
      confirmText: "Set '[setting]' to the selected state?",
      relatedQueryKeys: [queryKey],
    },
    {
      label: 'Set Status',
      type: 'POST',
      url: '/api/ExecCopilotSettings',
      icon: <CippIcons.Cog6ToothIcon />,
      data: { settingId: 'settingId' },
      condition: isProviderAccess,
      hideCondition: (row) => !isProviderAccess(row),
      hideBulk: true,
      fields: [
        {
          type: 'autoComplete',
          name: 'value',
          label: 'Desired state',
          multiple: false,
          creatable: false,
          options: [
            { label: 'All users', value: 'allUsers' },
            { label: 'No users', value: 'noUsers' },
          ],
          validators: { required: 'Choose a state' },
        },
      ],
      confirmText:
        "Set '[setting]' to the selected state? This replaces any selected users and groups. Allowing all users accepts Microsoft's terms for this provider on behalf of the tenant.",
      relatedQueryKeys: [queryKey],
    },
    ...Object.entries(aiProviderOptions).map(([settingId, options]) => ({
      label: 'Set Status',
      type: 'POST',
      url: '/api/ExecCopilotSettings',
      icon: <CippIcons.Cog6ToothIcon />,
      data: { settingId: 'settingId' },
      condition: (row) =>
        row.settingId === settingId && row.value !== 'notApplicable',
      hideCondition: (row) => row.settingId !== settingId,
      hideBulk: true,
      fields: [
        {
          type: 'autoComplete',
          name: 'value',
          label: 'Desired state',
          multiple: false,
          creatable: false,
          options,
          validators: { required: 'Choose a state' },
        },
      ],
      confirmText: "Set '[setting]' to the selected state?",
      relatedQueryKeys: [queryKey],
    })),
  ]

  return (
    <CippTablePage
      title="Copilot Settings"
      apiUrl="/api/ListCopilotSettings"
      queryKey={queryKey}
      simpleColumns={['setting', 'state']}
      actions={actions}
      tableFilter={
        <Alert severity="info">
          Changing flex routing needs the AI Administrator role: in the GDAP
          relationship, or on the account CIPP signs in with for direct tenants.
        </Alert>
      }
    />
  )
}

Page.getLayout = (page) => <DashboardLayout>{page}</DashboardLayout>

export default Page
