import { useEffect } from 'react'
import { useForm } from 'react-hook-form'
import { Button, Typography } from '@mui/material'
import { Grid } from '@mui/system'
import { Layout as DashboardLayout } from '../../../../layouts/index'
import { TabbedLayout } from '../../../../layouts/TabbedLayout'
import { CippHead } from '../../../../components/CippComponents/CippHead'
import CippButtonCard from '../../../../components/CippCards/CippButtonCard'
import CippFormComponent from '../../../../components/CippComponents/CippFormComponent'
import { CippFormTenantSelector } from '../../../../components/CippComponents/CippFormTenantSelector'
import { CippApiResults } from '../../../../components/CippComponents/CippApiResults'
import CippBecRemediationDefaults from '../../../../components/CippSettings/CippBecRemediationDefaults'
import { ApiGetCall, ApiPostCall } from '../../../../api/ApiCall'
import tabOptions from './tabOptions'

const Page = () => {
  const formControl = useForm({
    mode: 'onChange',
    defaultValues: {
      IncludedTenants: [],
      ExcludedTenants: [],
      CaseLevel: null,
      RemediateLevel: null,
      ProtectedAccounts: [],
      AlertDestinations: [],
      AlertWhenBehind: false,
      Rules: {},
    },
  })

  const settings = ApiGetCall({
    url: '/api/ExecAccountMonitorSettings?List=true',
    queryKey: 'AccountMonitorSettings',
  })
  const save = ApiPostCall({ relatedQueryKeys: ['AccountMonitorSettings'] })
  const saved = settings.data?.Results
  const levels = (saved?.Levels ?? []).map((level) => ({
    label: level,
    value: level,
  }))
  const rules = saved?.Rules ?? []
  const destinationOptions = [
    { label: 'Webhook', value: 'Webhook' },
    { label: 'Email', value: 'Email' },
    { label: 'PSA', value: 'PSA' },
  ]

  useEffect(() => {
    if (settings.isSuccess && saved) {
      formControl.reset({
        IncludedTenants: saved.IncludedTenants ?? [],
        ExcludedTenants: saved.ExcludedTenants ?? [],
        CaseLevel: saved.CaseLevel
          ? { label: saved.CaseLevel, value: saved.CaseLevel }
          : null,
        RemediateLevel: saved.RemediateLevel
          ? { label: saved.RemediateLevel, value: saved.RemediateLevel }
          : null,
        ProtectedAccounts: (saved.ProtectedAccounts ?? []).map((account) => ({
          label: account,
          value: account,
        })),
        AlertDestinations: (saved.AlertDestinations ?? []).map(
          (destination) => ({ label: destination, value: destination })
        ),
        AlertWhenBehind: !!saved.AlertWhenBehind,
        Rules: Object.fromEntries(
          (saved.Rules ?? []).map((rule) => [rule.Id, !!rule.Enabled])
        ),
      })
    }
  }, [settings.isSuccess, saved, formControl])

  const handleSave = () => {
    const { Rules, ...values } = formControl.getValues()
    save.mutate({
      url: '/api/ExecAccountMonitorSettings',
      data: {
        ...values,
        DisabledRules: rules
          .filter((rule) => Rules?.[rule.Id] === false)
          .map((rule) => rule.Id),
      },
    })
  }
  return (
    <>
      <CippHead title="Monitoring Settings" noTenant />
      <Grid container spacing={2} sx={{ p: 2 }}>
        <Grid size={{ lg: 6, xs: 12 }}>
          <CippButtonCard
            title="Account Monitoring"
            isFetching={settings.isLoading}
            CardButton={
              <Button
                variant="contained"
                size="small"
                onClick={handleSave}
                disabled={save.isPending || !settings.isSuccess}
              >
                {save.isPending ? 'Saving...' : 'Save'}
              </Button>
            }
          >
            <Grid container spacing={2}>
              <Grid size={{ xs: 12 }}>
                <Typography variant="body2">
                  Account Monitoring checks sign-ins and changes in the tenants
                  you include and flags accounts that look compromised. The
                  checks are automatic. Nobody at CyberDrain reviews flagged
                  accounts.
                </Typography>
              </Grid>
              <Grid size={{ xs: 12 }}>
                <Typography variant="subtitle2">Tenants</Typography>
              </Grid>
              <Grid size={{ md: 6, xs: 12 }}>
                <CippFormTenantSelector
                  name="IncludedTenants"
                  label="Included tenants"
                  valueField="customerId"
                  allTenants={true}
                  includeGroups={true}
                  required={false}
                  formControl={formControl}
                />
              </Grid>
              <Grid size={{ md: 6, xs: 12 }}>
                <CippFormTenantSelector
                  name="ExcludedTenants"
                  label="Excluded tenants"
                  valueField="customerId"
                  includeGroups={true}
                  required={false}
                  formControl={formControl}
                />
              </Grid>
              <Grid size={{ xs: 12 }}>
                <Typography variant="subtitle2">
                  When an account is flagged
                </Typography>
              </Grid>
              <Grid size={{ md: 6, xs: 12 }}>
                <CippFormComponent
                  type="autoComplete"
                  name="CaseLevel"
                  label="Start a BEC investigation from level"
                  options={levels}
                  creatable={false}
                  multiple={false}
                  formControl={formControl}
                />
              </Grid>
              <Grid size={{ md: 6, xs: 12 }}>
                <CippFormComponent
                  type="autoComplete"
                  name="RemediateLevel"
                  label="Also remediate automatically from level"
                  options={levels}
                  creatable={false}
                  multiple={false}
                  formControl={formControl}
                />
              </Grid>
              <Grid size={{ xs: 12 }}>
                <CippFormComponent
                  type="autoComplete"
                  name="ProtectedAccounts"
                  label="Accounts excluded from automatic remediation"
                  helperText="User principal names. Use * as a wildcard, for example svc-*@contoso.com."
                  options={[]}
                  creatable={true}
                  multiple={true}
                  formControl={formControl}
                />
              </Grid>
              <Grid size={{ xs: 12 }}>
                <Typography variant="subtitle2">Alerts</Typography>
              </Grid>
              <Grid size={{ md: 6, xs: 12 }}>
                <CippFormComponent
                  type="autoComplete"
                  name="AlertDestinations"
                  label="Alert destinations"
                  options={destinationOptions}
                  creatable={false}
                  multiple={true}
                  formControl={formControl}
                />
              </Grid>
              <Grid size={{ md: 6, xs: 12 }}>
                <CippFormComponent
                  type="switch"
                  name="AlertWhenBehind"
                  label="Alert when logs ingestion is failing or behind more than 1 hour"
                  formControl={formControl}
                />
              </Grid>
              <Grid size={{ xs: 12 }}>
                <Typography variant="subtitle2">Rules</Typography>
              </Grid>
              {rules.map((rule) => (
                <Grid key={rule.Id} size={{ xs: 12 }}>
                  <CippFormComponent
                    type="switch"
                    name={`Rules.${rule.Id}`}
                    label={rule.Label}
                    formControl={formControl}
                  />
                </Grid>
              ))}
              <Grid size={{ xs: 12 }}>
                <CippApiResults apiObject={save} />
              </Grid>
            </Grid>
          </CippButtonCard>
        </Grid>
        <Grid size={{ lg: 6, xs: 12 }}>
          <CippBecRemediationDefaults />
        </Grid>
      </Grid>
    </>
  )
}

Page.getLayout = (page) => (
  <DashboardLayout usesTenant={false}>
    <TabbedLayout tabOptions={tabOptions}>{page}</TabbedLayout>
  </DashboardLayout>
)

export default Page
