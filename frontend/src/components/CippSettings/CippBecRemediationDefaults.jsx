import { useMemo, useState } from 'react'
import {
  Button,
  Chip,
  FormControlLabel,
  Stack,
  Switch,
  Typography,
} from '@mui/material'
import { Grid } from '@mui/system'
import CippButtonCard from '../CippCards/CippButtonCard'
import { ApiGetCall, ApiPostCall } from '../../api/ApiCall'
import { CippApiResults } from '../CippComponents/CippApiResults'

const impactColor = {
  Low: 'default',
  Medium: 'info',
  High: 'warning',
  Critical: 'error',
}

// The instance-wide BEC containment defaults: one switch per action, saved together. Shown on the
// BEC Remediation Defaults page and on the Account Monitoring settings tab.
const CippBecRemediationDefaults = () => {
  // switches the technician changed since the defaults loaded, on top of the saved defaults
  const [changed, setChanged] = useState({})
  const defaults = ApiGetCall({
    url: '/api/ExecBECRemediationDefaults?List=true',
    queryKey: 'BecRemediationDefaults',
  })
  const save = ApiPostCall({
    relatedQueryKeys: ['BecRemediationDefaults', 'ListBECRemediationActions'],
  })
  const actions = useMemo(
    () => (Array.isArray(defaults.data?.Results) ? defaults.data.Results : []),
    [defaults.data]
  )
  const selected = useMemo(
    () => ({
      ...Object.fromEntries(actions.map((a) => [a.Id, !!a.DefaultSelected])),
      ...changed,
    }),
    [actions, changed]
  )

  const handleSave = () =>
    save.mutate({
      url: '/api/ExecBECRemediationDefaults',
      data: {
        DefaultActions: actions.filter((a) => selected[a.Id]).map((a) => a.Id),
      },
    })

  return (
    <CippButtonCard
      title="BEC Remediation Defaults"
      CardButton={
        <Button
          variant="contained"
          size="small"
          onClick={handleSave}
          disabled={save.isPending || !actions.some((a) => selected[a.Id])}
        >
          {save.isPending ? 'Saving...' : 'Save'}
        </Button>
      }
    >
      <Stack spacing={1.5}>
        <Typography variant="body2">
          Actions switched on here start selected in the BEC containment drawer,
          and run when remediation is called without a selection. Operators can
          still change the selection per case.
        </Typography>
        {defaults.isLoading && (
          <Typography variant="body2">Loading...</Typography>
        )}
        <CippApiResults apiObject={defaults} errorsOnly />
        <Grid container spacing={2}>
          {actions.map((action) => (
            <Grid key={action.Id} size={{ xs: 12 }}>
              <Stack spacing={0.25}>
                <Stack
                  direction="row"
                  spacing={1}
                  sx={{ alignItems: 'center' }}
                >
                  <FormControlLabel
                    control={
                      <Switch
                        size="small"
                        checked={!!selected[action.Id]}
                        onChange={(e) =>
                          setChanged((s) => ({
                            ...s,
                            [action.Id]: e.target.checked,
                          }))
                        }
                      />
                    }
                    label={
                      <Typography variant="subtitle2">
                        {action.Label}
                      </Typography>
                    }
                  />
                  <Chip
                    size="small"
                    variant="outlined"
                    label={action.Impact}
                    color={impactColor[action.Impact] || 'default'}
                  />
                </Stack>
                <Typography
                  variant="caption"
                  sx={{ color: 'text.secondary', pl: 5.5 }}
                >
                  {action.Description}
                </Typography>
              </Stack>
            </Grid>
          ))}
        </Grid>
        <CippApiResults apiObject={save} />
      </Stack>
    </CippButtonCard>
  )
}

export default CippBecRemediationDefaults
