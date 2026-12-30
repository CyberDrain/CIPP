import { useMemo } from 'react'
import { Button } from '@mui/material'
import { Layout as DashboardLayout } from '../../../layouts/index'
import { TabbedLayout } from '../../../layouts/TabbedLayout'
import { CippIcons } from '../../../utils/icon-registry'
import { CippTablePage } from '../../../components/CippComponents/CippTablePage.jsx'
import { CippApiDialog } from '../../../components/CippComponents/CippApiDialog'
import { useDialog } from '../../../hooks/use-dialog'
import { useSettings } from '../../../hooks/use-settings'
import { usePermissions } from '../../../hooks/use-permissions.js'
import tabOptions from './tabOptions'

const payAsYouGo = {
  field: 'billingMethods',
  compareType: 'valueEq',
  compareValue: 'payAsYouGo',
}

const creditLimit = {
  validate: (value) =>
    value === undefined ||
    value === null ||
    String(value).trim() === '' ||
    Number(value) >= 0 ||
    'Enter a number of credits, or leave blank for unlimited',
}

const alertThresholds = {
  validate: (value, formValues) => {
    const tokens = String(value ?? '')
      .split(/[,;\s]+/)
      .filter(Boolean)
    for (const token of tokens) {
      const number = Number(token.replace(/%$/, ''))
      if (token.endsWith('%')) {
        if (!Number.isInteger(number) || number < 1 || number > 100) {
          return `${token} must be a whole percentage from 1% to 100%`
        }
        if (!(Number(formValues.periodLimit) > 0)) {
          return 'Percentages need a monthly credit limit above 0. Use a number of credits instead.'
        }
      } else if (!(number > 0)) {
        return `${token} must be a percentage or a number of credits`
      }
    }
    return true
  },
}

const policyFields = (tenant, isNew) => [
  {
    type: 'textField',
    name: 'displayName',
    label: 'Policy name (10-64 letters, digits and spaces)',
    required: true,
    validators: isNew
      ? {
          required: 'Enter a policy name',
          pattern: {
            value: /^[A-Za-z0-9 ]{10,64}$/,
            message: 'Use 10-64 letters, digits and spaces',
          },
        }
      : { required: 'Enter a policy name' },
  },
  ...(isNew
    ? [
        {
          type: 'autoComplete',
          name: 'scope',
          label: 'Applies to (cannot be changed later)',
          multiple: false,
          creatable: false,
          required: true,
          validators: {
            validate: (value) =>
              !!(value?.value ?? value) || 'Choose who the policy applies to',
            deps: ['assignedGroups'],
          },
          options: [
            { label: 'All users', value: 'allUsers' },
            { label: 'Selected security groups', value: 'selectedGroups' },
          ],
        },
      ]
    : []),
  {
    type: 'textField',
    name: 'periodLimit',
    label:
      'Monthly credit limit for the policy (blank for unlimited, 0 blocks use)',
    validators: { ...creditLimit, deps: ['alertThresholds'] },
  },
  {
    type: 'textField',
    name: 'perUserLimit',
    label: 'Monthly credit limit per user (blank for unlimited)',
    validators: creditLimit,
  },
  {
    type: 'autoComplete',
    name: 'enabledServices',
    label: 'Copilot services the policy governs',
    multiple: true,
    creatable: true,
    required: true,
    validators: {
      validate: (value) =>
        (Array.isArray(value) ? value.length > 0 : !!value) ||
        'Choose at least one service',
    },
    options: [
      { label: 'Cowork', value: 'cowork' },
      { label: 'Work IQ', value: 'workIQ' },
    ],
  },
  {
    type: 'autoComplete',
    name: 'billingMethods',
    label: 'How credits are paid for',
    multiple: true,
    creatable: false,
    options: [
      { label: 'Prepaid credits', value: 'prepaidCredits' },
      { label: 'Pay-as-you-go (Azure subscription)', value: 'payAsYouGo' },
    ],
  },
  {
    type: 'textField',
    name: 'billingSubscriptionId',
    label: 'Azure subscription ID to charge',
    required: true,
    validators: {
      required: 'Enter the Azure subscription ID',
      pattern: {
        value:
          /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i,
        message:
          'Enter a subscription ID, such as 00000000-0000-0000-0000-000000000000',
      },
    },
    condition: payAsYouGo,
  },
  {
    type: 'textField',
    name: 'billingResourceGroup',
    label: 'Azure resource group',
    required: true,
    validators: { required: 'Enter the Azure resource group' },
    condition: payAsYouGo,
  },
  {
    type: 'textField',
    name: 'billingRegion',
    label: 'Billing region, such as UnitedStates',
    required: true,
    validators: { required: 'Enter the billing region' },
    condition: payAsYouGo,
  },
  {
    type: 'autoComplete',
    name: 'assignedGroups',
    label: 'Security groups (selected-groups policies only)',
    multiple: true,
    validators: {
      validate: (value, formValues, row) =>
        (formValues.scope?.value ?? formValues.scope ?? row?.scope) !==
          'selectedGroups' ||
        (Array.isArray(value) ? value.length > 0 : !!value) ||
        'Choose at least one group',
    },
    ...(isNew
      ? {
          required: true,
          condition: {
            field: 'scope',
            compareType: 'valueEq',
            compareValue: 'selectedGroups',
          },
        }
      : {}),
    creatable: false,
    api: {
      url: '/api/ListGraphRequest',
      dataKey: 'Results',
      data: {
        Endpoint: 'groups',
        $select: 'id,displayName',
        $filter: 'securityEnabled eq true',
        $top: 999,
      },
      labelField: 'displayName',
      valueField: 'id',
      queryKey: `ListGroups-CopilotCost-${tenant}`,
    },
  },
  {
    type: 'switch',
    name: 'alertsEnabled',
    label: 'Send alert emails',
    validators: { deps: ['recipients'] },
  },
  {
    type: 'textField',
    name: 'alertThresholds',
    label: 'Alert thresholds, such as 80% or 5000 credits',
    validators: alertThresholds,
  },
  {
    type: 'autoComplete',
    name: 'recipients',
    label: 'Alert recipients',
    multiple: true,
    creatable: false,
    validators: {
      validate: (value, formValues) =>
        !formValues.alertsEnabled ||
        (Array.isArray(value) ? value.length > 0 : !!value) ||
        'Alert emails need at least one recipient',
    },
    api: {
      url: '/api/ListGraphRequest',
      dataKey: 'Results',
      data: {
        Endpoint: 'users',
        $select: 'id,displayName,userPrincipalName',
        $top: 999,
      },
      labelField: 'userPrincipalName',
      valueField: 'id',
      queryKey: `ListUsers-CopilotCost-${tenant}`,
    },
  },
]

const Page = () => {
  const tenant = useSettings().currentTenant
  const queryKey = `ListCopilotSpendingPolicies-${tenant}`
  const addDialog = useDialog()
  const { checkPermissions } = usePermissions()
  const canWrite = checkPermissions(['Tenant.AI.ReadWrite'])

  const actions = useMemo(
    () =>
      canWrite
        ? [
            {
              label: 'Edit Policy',
              type: 'POST',
              url: '/api/AddCopilotSpendingPolicy',
              icon: <CippIcons.PencilIcon />,
              data: { id: 'id' },
              setDefaultValues: true,
              fields: policyFields(tenant, false),
              confirmText: "Save changes to '[displayName]'?",
              relatedQueryKeys: [queryKey],
            },
            {
              label: 'Delete Policy',
              type: 'POST',
              url: '/api/RemoveCopilotSpendingPolicy',
              icon: <CippIcons.TrashIcon />,
              data: { id: 'id', displayName: 'displayName' },
              confirmText:
                "Delete '[displayName]'? The users it covers will no longer be capped by it.",
              color: 'danger',
              relatedQueryKeys: [queryKey],
            },
          ]
        : [],
    [tenant, canWrite, queryKey]
  )

  return (
    <>
      <CippTablePage
        title="Copilot Spending Policies"
        apiUrl="/api/ListCopilotSpendingPolicies"
        queryKey={queryKey}
        actions={actions}
        simpleColumns={[
          'displayName',
          'appliesTo',
          'status',
          'periodLimitText',
          'perUserLimitText',
          'enabledServices',
          'assignedGroups',
          'billingMethods',
          'alertsEnabled',
          'alertThresholds',
          'recipients',
        ]}
        offCanvas={{
          extendedInfoFields: [
            'displayName',
            'appliesTo',
            'status',
            'periodLimitText',
            'perUserLimitText',
            'enabledServices',
            'disabledServices',
            'assignedGroups',
            'billingMethods',
            'billingSubscriptionId',
            'billingResourceGroup',
            'billingRegion',
            'billingProvisioning',
            'alertsEnabled',
            'alertThresholds',
            'recipients',
            'createdDateTime',
            'lastModifiedDateTime',
          ],
          actions,
        }}
        cardButton={
          canWrite ? (
            <Button
              onClick={addDialog.handleOpen}
              startIcon={<CippIcons.PlusIcon />}
            >
              Add Spending Policy
            </Button>
          ) : null
        }
      />
      <CippApiDialog
        title="Add Spending Policy"
        createDialog={addDialog}
        fields={policyFields(tenant, true)}
        allowResubmit
        api={{
          url: '/api/AddCopilotSpendingPolicy',
          type: 'POST',
          confirmText:
            'Create this spending policy? It stays disabled until Microsoft finishes setting it up.',
          relatedQueryKeys: [queryKey],
        }}
      />
    </>
  )
}

Page.getLayout = (page) => (
  <DashboardLayout>
    <TabbedLayout tabOptions={tabOptions}>{page}</TabbedLayout>
  </DashboardLayout>
)

export default Page
