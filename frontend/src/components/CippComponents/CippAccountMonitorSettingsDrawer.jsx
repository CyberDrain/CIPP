import { useEffect, useMemo, useState } from 'react'
import { useForm } from 'react-hook-form'
import { Button, Stack, Typography } from '@mui/material'
import { Grid } from '@mui/system'
import { CippOffCanvas } from './CippOffCanvas'
import CippFormComponent from './CippFormComponent'
import { CippFormTenantSelector } from './CippFormTenantSelector'
import { CippApiResults } from './CippApiResults'
import { ApiGetCall, ApiPostCall } from '../../api/ApiCall'

const destinationOptions = [
  { label: 'Webhook', value: 'Webhook' },
  { label: 'Email', value: 'Email' },
  { label: 'PSA', value: 'PSA' },
]
const option = (value) => (value ? { label: value, value } : null)

// The monitoring settings for All Tenants, a tenant group or a tenant. With no row it adds new
// ones and asks what they are for. With a row it edits that row's settings, or with customise
// it copies the settings a tenant inherits into settings of its own.
export const CippAccountMonitorSettingsDrawer = ({
  row,
  customise = false,
  visible,
  onClose,
  relatedQueryKeys,
}) => {
  const [confirmRemove, setConfirmRemove] = useState(false)
  const choices = ApiGetCall({
    url: '/api/ExecAccountMonitorSettings?List=true',
    queryKey: 'AccountMonitorChoices',
    waiting: visible,
  })
  const rules = useMemo(
    () => choices.data?.Results?.Rules ?? [],
    [choices.data]
  )
  const levels = (choices.data?.Results?.Levels ?? []).map(option)
  const save = ApiPostCall({ relatedQueryKeys })
  const remove = ApiPostCall({ relatedQueryKeys })

  const formControl = useForm({
    mode: 'onChange',
    defaultValues: {
      Targets: [],
      CaseLevel: null,
      RemediateLevel: null,
      ProtectedAccounts: [],
      IgnoredAccounts: [],
      AlertDestinations: destinationOptions,
      AlertWhenBehind: false,
      AlertOnAnyFlag: false,
      Rules: {},
    },
  })

  useEffect(() => {
    if (!visible) return
    const off = row?.DisabledRules ?? []
    formControl.reset({
      Targets: [],
      CaseLevel: option(row?.CaseLevel),
      RemediateLevel: option(row?.RemediateLevel),
      ProtectedAccounts: (row?.ProtectedAccounts ?? []).map(option),
      IgnoredAccounts: (row?.IgnoredAccounts ?? []).map(option),
      AlertDestinations: row
        ? (row.AlertDestinations ?? []).map(option)
        : destinationOptions,
      AlertWhenBehind: !!row?.AlertWhenBehind,
      AlertOnAnyFlag: !!row?.AlertOnAnyFlag,
      Rules: Object.fromEntries(
        rules.map((rule) => [rule.Id, !off.includes(rule.Id)])
      ),
    })
  }, [visible, row, rules, formControl])

  const isEntry = row && row.Type !== 'Tenant'
  const title = !row
    ? 'Add tenant'
    : customise
      ? `Customise settings for ${row.Tenant}`
      : `Settings for ${row.Name}`

  const handleClose = () => {
    setConfirmRemove(false)
    save.reset()
    remove.reset()
    onClose()
  }

  const handleSave = () => {
    const { Rules, Targets, ...values } = formControl.getValues()
    const fixedTarget = row && {
      value: row.EntryId,
      label: customise || row.Type === 'Tenant' ? row.Tenant : row.Name,
      type: row.Type,
    }
    save.mutate({
      url: '/api/ExecAccountMonitorSettings',
      data: {
        Action: 'Save',
        Targets: fixedTarget ? [fixedTarget] : Targets,
        ...values,
        DisabledRules: rules
          .filter((rule) => Rules?.[rule.Id] === false)
          .map((rule) => rule.Id),
      },
    })
  }

  const handleRemove = () => {
    if (!confirmRemove) {
      setConfirmRemove(true)
      return
    }
    remove.mutate({
      url: '/api/ExecAccountMonitorSettings',
      data: { Action: 'Remove', EntryId: row.EntryId },
    })
  }

  return (
    <CippOffCanvas
      title={title}
      visible={visible}
      onClose={handleClose}
      size="lg"
      footer={
        <Stack spacing={2}>
          <CippApiResults apiObject={save} />
          <CippApiResults apiObject={remove} />
          <Stack
            direction="row"
            spacing={1}
            sx={{ justifyContent: 'flex-end' }}
          >
            {isEntry && !customise && (
              <Button
                variant="outlined"
                color="error"
                onClick={handleRemove}
                disabled={remove.isPending || remove.isSuccess}
              >
                {confirmRemove
                  ? 'Select again to confirm'
                  : row.Type === 'AllTenants'
                    ? 'Remove All Tenants rule'
                    : 'Remove tenant group rule'}
              </Button>
            )}
            <Button variant="outlined" onClick={handleClose}>
              Close
            </Button>
            <Button
              variant="contained"
              onClick={handleSave}
              disabled={save.isPending || !choices.isSuccess}
            >
              {save.isPending ? 'Saving...' : 'Save'}
            </Button>
          </Stack>
        </Stack>
      }
    >
      <Grid container spacing={2}>
        {customise && (
          <Grid size={{ xs: 12 }}>
            <Typography variant="body2" color="text.secondary">
              {row.Tenant} now follows the settings of{' '}
              {row.Source === 'AllTenants' ? 'All Tenants' : 'its tenant group'}
              . Saving gives it settings of its own, and later changes to those
              shared settings no longer reach it.
            </Typography>
          </Grid>
        )}
        {!row && (
          <Grid size={{ xs: 12 }}>
            <CippFormTenantSelector
              name="Targets"
              label="Monitor"
              valueField="customerId"
              allTenants={true}
              includeGroups={true}
              formControl={formControl}
            />
          </Grid>
        )}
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
          <CippFormComponent
            type="autoComplete"
            name="IgnoredAccounts"
            label="Accounts that are not monitored"
            helperText="Your own admin and service accounts, for example msp-admin@*. Nothing these accounts do is checked or flagged."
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
            name="AlertOnAnyFlag"
            label="Send alert on any flagged account"
            helperText="Off: an alert is only sent when a BEC case or automatic remediation starts."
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
          <Grid key={rule.Id} size={{ md: 6, xs: 12 }}>
            <CippFormComponent
              type="switch"
              name={`Rules.${rule.Id}`}
              label={rule.Label}
              formControl={formControl}
            />
          </Grid>
        ))}
      </Grid>
    </CippOffCanvas>
  )
}

export default CippAccountMonitorSettingsDrawer
