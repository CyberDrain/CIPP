import { Box, Stack, Grid } from '@mui/system'
import { Chip, Typography } from '@mui/material'
import { alpha } from '@mui/material/styles'
import { CippDataTable } from '../CippTable/CippDataTable'
import CippButtonCard from '../CippCards/CippButtonCard'
import { CippBecRemediationHistory } from './CippBecRemediationHistory'
import { ApiGetCall } from '../../api/ApiCall'

const levelColor = {
  Critical: 'error',
  High: 'error',
  Medium: 'warning',
  Low: 'success',
}

// One flagged account: the level and why, laid out like the BEC case header, then where each
// finding came from and what CIPP did. The body of the row's information panel.
export const CippAccountMonitorDetection = ({ row }) => {
  const findings = Array.isArray(row?.Findings) ? row.Findings : []
  const color = levelColor[row?.Level] ?? 'primary'
  const evidence = ApiGetCall({
    url: '/api/ListAccountMonitorFindings',
    data: {
      tenantFilter: row?.Tenant,
      userPrincipalName: row?.UserPrincipalName,
      start: row?.Start,
      InvalidateCIPPCache: true,
    },
    // the last finding's time is in the key, so a detection that gained findings is read again
    queryKey: `ListAccountMonitorFindings-${row?.Tenant}-${row?.UserPrincipalName}-${row?.Start}-${row?.LastFlagged}`,
  })

  return (
    <Stack spacing={2}>
      <CippButtonCard
        variant="outlined"
        title={
          <Stack
            direction="row"
            spacing={1.5}
            useFlexGap
            sx={{ alignItems: 'center', flexWrap: 'wrap', minWidth: 0 }}
          >
            <Typography variant="h6" sx={{ wordBreak: 'break-all' }}>
              {row?.UserPrincipalName}
            </Typography>
            <Chip
              color={levelColor[row?.Level] ?? 'default'}
              label={`${row?.Level} · ${row?.Score}`}
            />
            {row?.CaseId && (
              <Chip
                size="small"
                variant="outlined"
                label={`Case ${row.CaseId}`}
              />
            )}
          </Stack>
        }
      >
        <Grid container spacing={2}>
          <Grid size={{ xs: 12, sm: 3, md: 2 }}>
            <Box
              sx={{
                borderRadius: 2,
                p: 1.5,
                textAlign: 'center',
                bgcolor: (theme) => alpha(theme.palette[color].main, 0.12),
              }}
            >
              <Typography variant="caption" color="text.secondary">
                score
              </Typography>
              <Typography
                variant="h3"
                color={`${color}.main`}
                sx={{ lineHeight: 1.1 }}
              >
                {row?.Score ?? '—'}
              </Typography>
              <Typography variant="subtitle2" color={`${color}.main`}>
                {row?.Level}
              </Typography>
              <Typography
                variant="caption"
                color="text.secondary"
                sx={{ display: 'block' }}
              >
                Critical ≥ {row?.Levels?.Critical} · High ≥ {row?.Levels?.High}{' '}
                · Medium ≥ {row?.Levels?.Medium}
              </Typography>
            </Box>
          </Grid>

          <Grid size={{ xs: 12, sm: 9, md: 6 }}>
            <Typography variant="caption" color="text.secondary">
              Why — {findings.length} finding
              {findings.length === 1 ? '' : 's'} within 24 hours. A score is a
              prompt to look, not a verdict.
            </Typography>
            <Stack spacing={0.5} sx={{ mt: 1 }}>
              {findings.map((finding) => (
                <Stack
                  key={finding.Rule}
                  direction="row"
                  spacing={1}
                  alignItems="center"
                  sx={{ borderRadius: 1, px: 0.5 }}
                >
                  <Chip
                    size="small"
                    color={
                      finding.Learning
                        ? 'default'
                        : finding.Weight >= 4
                          ? 'error'
                          : 'warning'
                    }
                    label={finding.Learning ? '+0' : `+${finding.Weight}`}
                    sx={{ minWidth: 44 }}
                  />
                  <Typography variant="body2" sx={{ flex: 1 }}>
                    {finding.Label}
                  </Typography>
                  <Typography variant="caption" color="text.secondary">
                    {finding.Count}
                  </Typography>
                </Stack>
              ))}
            </Stack>
            {findings.some((finding) => finding.Learning) && (
              <Typography
                variant="caption"
                color="warning.main"
                sx={{ display: 'block', mt: 1 }}
              >
                CIPP is still learning what is normal for this account, so the
                findings marked +0 are listed without adding to the score.
              </Typography>
            )}
          </Grid>

          <Grid size={{ xs: 12, md: 4 }}>
            <Typography variant="caption" color="text.secondary">
              What CIPP did
            </Typography>
            <Typography variant="body2" sx={{ mt: 0.5 }}>
              {row?.CaseId
                ? 'Started a BEC investigation for this account.'
                : 'No BEC investigation was started.'}{' '}
              {row?.Remediated
                ? 'Ran automatic remediation, listed below.'
                : 'No automatic remediation ran.'}
            </Typography>
            <Typography
              variant="caption"
              color="text.secondary"
              sx={{ display: 'block', mt: 1 }}
            >
              Nobody at CyberDrain reviews flagged accounts. Review this account
              yourself.
            </Typography>
          </Grid>
        </Grid>
      </CippButtonCard>

      <CippDataTable
        noCard={true}
        title="What was found"
        data={Array.isArray(evidence.data) ? evidence.data : []}
        isFetching={evidence.isFetching}
        simpleColumns={[
          'Finding',
          'EventDateTime',
          'Address',
          'Country',
          'Network',
          'Details',
        ]}
      />

      <CippBecRemediationHistory
        becData={{ Run: { Containment: row?.Remediation } }}
      />
    </Stack>
  )
}

export default CippAccountMonitorDetection
