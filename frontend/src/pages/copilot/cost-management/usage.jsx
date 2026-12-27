import { CippHead } from '../../../components/CippComponents/CippHead'
import {
  Alert,
  Box,
  Card,
  CardContent,
  CardHeader,
  Divider,
  Stack,
} from '@mui/material'
import { Grid } from '@mui/system'
import { useForm, useWatch } from 'react-hook-form'
import { Layout as DashboardLayout } from '../../../layouts/index'
import { TabbedLayout } from '../../../layouts/TabbedLayout'
import { ApiGetCall } from '../../../api/ApiCall'
import { CippInfoBar } from '../../../components/CippCards/CippInfoBar'
import { CippChartCard } from '../../../components/CippCards/CippChartCard'
import { CippPropertyListCard } from '../../../components/CippCards/CippPropertyListCard'
import { CippDataTable } from '../../../components/CippTable/CippDataTable'
import CippFormComponent from '../../../components/CippComponents/CippFormComponent'
import { CippFormUserSelector } from '../../../components/CippComponents/CippFormUserSelector'
import { CippIcons } from '../../../utils/icon-registry'
import { getCippError } from '../../../utils/get-cipp-error'
import { useSettings } from '../../../hooks/use-settings'
import tabOptions from './tabOptions'

const serviceNames = { cowork: 'Cowork', workIQ: 'Work IQ' }
const serviceName = (id) => serviceNames[id] ?? id
const credits = (value) => {
  if (value === null || value === undefined || value === '') return '-'
  return Number.isNaN(Number(value)) ? value : Number(value).toLocaleString()
}

// Microsoft reports a day's usage once the UTC day is over.
const dayOptions = Array.from({ length: 30 }, (_, index) => {
  const now = new Date()
  const date = new Date(
    Date.UTC(
      now.getUTCFullYear(),
      now.getUTCMonth(),
      now.getUTCDate() - index - 1
    )
  )
  return {
    label: date.toLocaleDateString(undefined, {
      weekday: 'short',
      day: 'numeric',
      month: 'short',
      timeZone: 'UTC',
    }),
    value: date.toISOString().slice(0, 10),
  }
})

const monthOptions = Array.from({ length: 12 }, (_, index) => {
  const date = new Date()
  date.setDate(1)
  date.setMonth(date.getMonth() - index)
  return {
    label: date.toLocaleString(undefined, { month: 'short', year: 'numeric' }),
    value: `${date.getFullYear()}-${String(date.getMonth() + 1).padStart(2, '0')}`,
  }
})

const Picker = ({ name, label, options, formControl }) => (
  <Box sx={{ width: { xs: 140, sm: 180 } }}>
    <CippFormComponent
      type="autoComplete"
      name={name}
      label={label}
      multiple={false}
      creatable={false}
      disableClearable
      options={options}
      formControl={formControl}
    />
  </Box>
)

const UsageChart = ({ title, query, labelOf, picker }) => {
  const rows = query.isSuccess && Array.isArray(query.data) ? query.data : []
  return (
    <Stack spacing={1} sx={{ height: '100%' }}>
      <CippChartCard
        title={title}
        headerAction={picker}
        isFetching={query.isFetching}
        chartType="donut"
        labels={rows.map(labelOf)}
        chartSeries={rows.map((row) => Number(row.consumedQuantity) || 0)}
        totalLabel="Credits used"
      />
      {query.isError && (
        <Alert severity="error">{getCippError(query.error)}</Alert>
      )}
    </Stack>
  )
}

const Page = () => {
  const tenant = useSettings().currentTenant
  const formControl = useForm({
    mode: 'onChange',
    defaultValues: { day: dayOptions[0], month: monthOptions[0] },
  })
  const day = useWatch({ control: formControl.control, name: 'day' })
  const month = useWatch({ control: formControl.control, name: 'month' })
  const user = useWatch({ control: formControl.control, name: 'userId' })

  const balance = ApiGetCall({
    url: '/api/ListCopilotCreditBalance',
    data: { tenantFilter: tenant },
    queryKey: `ListCopilotCreditBalance-${tenant}`,
  })
  const funding = ApiGetCall({
    url: '/api/ListCopilotCreditUsage',
    data: { tenantFilter: tenant, report: 'funding', month: month?.value },
    queryKey: `ListCopilotCreditUsage-${tenant}-funding-${month?.value}`,
  })
  const services = ApiGetCall({
    url: '/api/ListCopilotCreditUsage',
    data: { tenantFilter: tenant, report: 'service', date: day?.value },
    queryKey: `ListCopilotCreditUsage-${tenant}-service-${day?.value}`,
  })
  const userBalance = ApiGetCall({
    url: '/api/ListCopilotUserBalance',
    data: { tenantFilter: tenant, userId: user?.value },
    queryKey: `ListCopilotUserBalance-${tenant}-${user?.value}`,
    waiting: !!user?.value,
  })

  const balanceRows = Array.isArray(balance.data) ? balance.data : []
  const prepaid = balanceRows.find(
    (row) => row.billingMethod === 'prepaidCredits'
  )
  const payAsYouGo = balanceRows.find(
    (row) => row.billingMethod === 'payAsYouGo'
  )
  const lastUpdated = balanceRows.find((row) => row.lastUpdated)?.lastUpdated
  const userRows = Array.isArray(userBalance.data) ? userBalance.data : []

  const usageTable = (report, title, columns) => (
    <CippDataTable
      title={`${title} on ${day?.label}`}
      queryKey={`ListCopilotCreditUsage-${tenant}-${report}-${day?.value}`}
      api={{
        url: '/api/ListCopilotCreditUsage',
        data: { tenantFilter: tenant, report, date: day?.value },
      }}
      simpleColumns={columns}
    />
  )

  return (
    <Box sx={{ flexGrow: 1, py: 2 }}>
      <CippHead title="Copilot Usage" />
      <Stack spacing={2} sx={{ px: 3 }}>
        <CippInfoBar
          isFetching={balance.isFetching}
          data={[
            {
              name: 'Prepaid credits remaining',
              data: prepaid?.purchasedQuantity
                ? `${credits(prepaid.remainingQuantity)} of ${credits(prepaid.purchasedQuantity)}`
                : prepaid
                  ? 'None purchased'
                  : '-',
              icon: <CippIcons.ShoppingCart />,
            },
            {
              name: 'Prepaid credits used',
              data: credits(prepaid?.consumedQuantity),
              icon: <CippIcons.Bolt />,
            },
            {
              name: 'Pay-as-you-go credits used',
              data: credits(payAsYouGo?.consumedQuantity),
              icon: <CippIcons.Receipt />,
            },
            {
              name: 'Balance updated',
              data: lastUpdated ? new Date(lastUpdated).toLocaleString() : '-',
              icon: <CippIcons.Schedule />,
            },
          ]}
        />
        {balance.isError && (
          <Alert severity="error">{getCippError(balance.error)}</Alert>
        )}

        <Grid container spacing={2}>
          <Grid size={{ xs: 12, md: 6 }}>
            <UsageChart
              title="Credits used by funding source"
              query={funding}
              labelOf={(row) => row.fundingClass}
              picker={
                <Picker
                  name="month"
                  label="Month"
                  options={monthOptions}
                  formControl={formControl}
                />
              }
            />
          </Grid>
          <Grid size={{ xs: 12, md: 6 }}>
            <UsageChart
              title="Credits used by service"
              query={services}
              labelOf={(row) => serviceName(row.serviceId)}
              picker={
                <Picker
                  name="day"
                  label="Day (UTC)"
                  options={dayOptions}
                  formControl={formControl}
                />
              }
            />
          </Grid>
          <Grid size={{ xs: 12 }}>
            {usageTable('groups', 'Credits by security group', [
              'displayName',
              'consumedQuantity',
              'sessionCount',
            ])}
          </Grid>
          <Grid size={{ xs: 12 }}>
            {usageTable('users', 'Credits by user', [
              'displayName',
              'userPrincipalName',
              'consumedQuantity',
              'sessionCount',
            ])}
          </Grid>
        </Grid>

        <Card>
          <CardHeader title="Check a user's Copilot credits" />
          <Divider />
          <CardContent>
            <Stack spacing={2}>
              <CippFormUserSelector
                formControl={formControl}
                name="userId"
                label="User"
                multiple={false}
              />
              {userBalance.isError && (
                <Alert severity="error">
                  {getCippError(userBalance.error)}
                </Alert>
              )}
              {userBalance.isSuccess &&
                !userBalance.isFetching &&
                userRows.length === 0 && (
                  <Alert severity="info">
                    {user?.label} has no Copilot credit use this month, so
                    Microsoft has no balance to show yet.
                  </Alert>
                )}
              {(userBalance.isFetching || userRows.length > 0) && (
                <Grid container spacing={2}>
                  {(userBalance.isFetching
                    ? [{ serviceId: '' }]
                    : userRows
                  ).map((row) => (
                    <Grid key={row.serviceId} size={{ xs: 12, md: 6 }}>
                      <CippPropertyListCard
                        title={serviceName(row.serviceId) || 'Loading'}
                        isFetching={userBalance.isFetching}
                        showDivider={false}
                        propertyItems={[
                          {
                            label: 'Can use credits',
                            value: row.isConsumptionAllowed ? 'Yes' : 'No',
                          },
                          { label: 'Reason', value: row.accessDecisionReason },
                          {
                            label: 'Credits used',
                            value: credits(row.consumedQuantity),
                          },
                          {
                            label: 'Credits remaining',
                            value: credits(row.remainingQuantity),
                          },
                          {
                            label: 'Per-user limit',
                            value: credits(row.perUserLimit),
                          },
                          {
                            label: 'Policy monthly limit',
                            value: credits(row.periodLimit),
                          },
                        ]}
                      />
                    </Grid>
                  ))}
                </Grid>
              )}
            </Stack>
          </CardContent>
        </Card>
      </Stack>
    </Box>
  )
}

Page.getLayout = (page) => (
  <DashboardLayout>
    <TabbedLayout tabOptions={tabOptions}>{page}</TabbedLayout>
  </DashboardLayout>
)

export default Page
