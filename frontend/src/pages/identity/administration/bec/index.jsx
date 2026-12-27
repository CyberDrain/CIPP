import dynamic from 'next/dynamic'
import Link from 'next/link'
import {
  Box,
  Button,
  Card,
  CardContent,
  CardHeader,
  Chip,
  Container,
  Divider,
  Link as MuiLink,
  Skeleton,
  Stack,
  Typography,
} from '@mui/material'
import { Grid } from '@mui/system'
import { Layout as DashboardLayout } from '../../../../layouts/index'
import { TabbedLayout } from '../../../../layouts/TabbedLayout'
import { CippIcons } from '../../../../utils/icon-registry'
import { ApiGetCall } from '../../../../api/ApiCall'
import { useSettings } from '../../../../hooks/use-settings'
import { getCippError } from '../../../../utils/get-cipp-error'
import { describeAge } from '../../../../utils/alert-lifecycle'
import tabOptions from './tabOptions'

const CippMap = dynamic(
  () => import('../../../../components/CippComponents/CippMap'),
  { ssr: false }
)

const CASES = '/identity/administration/bec/cases'
const FLAGGED = '/identity/administration/bec/flagged-accounts'
const MONITORING = '/identity/administration/bec/monitoring'
const MAP_HEIGHT = 460

const levelColor = {
  Critical: 'error',
  High: 'error',
  Medium: 'warning',
  Low: 'info',
}
const rows = (data) => (Array.isArray(data) ? data : [])
const counted = (count, singular, plural) =>
  `${count} ${count === 1 ? singular : plural}`
const newest = (list, when) =>
  [...list]
    .sort(
      (a, b) =>
        (new Date(when(b) || 0).getTime() || 0) -
        (new Date(when(a) || 0).getTime() || 0)
    )
    .slice(0, 5)
// the map zooms on the mouse wheel: keep the wheel inside a long list of accounts so it scrolls
const keepWheel = (element) =>
  element?.addEventListener('wheel', (event) => event.stopPropagation())
const caseLink = (row) =>
  `/identity/administration/bec/case?userId=${encodeURIComponent(
    row.UserId ?? ''
  )}&caseId=${encodeURIComponent(row.CaseId ?? '')}&tenantFilter=${encodeURIComponent(
    row.Tenant ?? ''
  )}`

// One card of the overview: the same shell as the dashboard's Service health card, so every
// card on the page has the same header, height and loading, error and empty states.
const OverviewCard = ({ icon, title, href, query, chips, empty, children }) => (
  <Card sx={{ height: '100%' }}>
    <CardHeader
      title={
        <MuiLink
          component={Link}
          href={href}
          color="inherit"
          underline="hover"
          sx={{ display: 'inline-flex', alignItems: 'center', gap: 1 }}
        >
          {icon}
          <Typography variant="subtitle1">{title}</Typography>
        </MuiLink>
      }
      action={
        <Button
          component={Link}
          href={href}
          size="small"
          startIcon={<CippIcons.OpenInNew />}
        >
          View all
        </Button>
      }
      sx={{ pb: 1 }}
    />
    <Divider />
    <CardContent>
      {query.isLoading ? (
        <Stack spacing={1.5}>
          <Skeleton variant="rounded" height={28} width="60%" />
          <Skeleton variant="rounded" height={44} />
          <Skeleton variant="rounded" height={44} />
          <Skeleton variant="rounded" height={44} />
        </Stack>
      ) : query.isError ? (
        <Typography
          variant="body2"
          color="error"
          sx={{ py: 2, textAlign: 'center' }}
        >
          {getCippError(query.error)}
        </Typography>
      ) : (
        <>
          <Stack
            useFlexGap
            direction="row"
            sx={{ mb: 1.5, flexWrap: 'wrap', gap: 1 }}
          >
            {chips}
          </Stack>
          {children ?? (
            <Typography
              variant="body2"
              sx={{ color: 'text.secondary', py: 2, textAlign: 'center' }}
            >
              {empty}
            </Typography>
          )}
        </>
      )}
    </CardContent>
  </Card>
)

// One line of a card: what it is, a line of detail under it, and its state as a chip.
const OverviewRow = ({ href, title, detail, chip, chipColor }) => (
  <Box
    component={Link}
    href={href}
    sx={{
      display: 'flex',
      alignItems: 'center',
      justifyContent: 'space-between',
      gap: 1,
      py: 1,
      color: 'inherit',
      textDecoration: 'none',
      '&:hover': { backgroundColor: 'action.hover' },
    }}
  >
    <Box sx={{ minWidth: 0, flex: 1 }}>
      <Typography variant="body2" noWrap title={title} sx={{ fontWeight: 500 }}>
        {title}
      </Typography>
      <Typography
        variant="caption"
        component="div"
        noWrap
        title={detail}
        sx={{ color: 'text.secondary' }}
      >
        {detail}
      </Typography>
    </Box>
    {chip && (
      <Chip
        size="small"
        variant="outlined"
        color={chipColor ?? 'default'}
        label={chip}
        sx={{ flexShrink: 0 }}
      />
    )}
  </Box>
)

const rowList = (list) =>
  list.length > 0 ? (
    <Stack divider={<Divider flexItem />}>{list}</Stack>
  ) : undefined

const Page = () => {
  const tenant = useSettings().currentTenant
  const live = { tenantFilter: tenant, InvalidateCIPPCache: true }

  const cases = ApiGetCall({
    url: '/api/ListBECReports',
    data: { tenantFilter: tenant },
    queryKey: `ListBECReports-overview-${tenant}`,
  })
  const flagged = ApiGetCall({
    url: '/api/ListAccountMonitorDetections',
    data: live,
    queryKey: `ListAccountMonitorDetections-overview-${tenant}`,
  })
  const status = ApiGetCall({
    url: '/api/ListAccountMonitorStatus',
    data: live,
    queryKey: `ListAccountMonitorStatus-overview-${tenant}`,
  })
  const places = ApiGetCall({
    url: '/api/ListAccountMonitorSignInMap',
    data: live,
    queryKey: `ListAccountMonitorSignInMap-${tenant}`,
  })

  const allCases = rows(cases.data)
  const runningCases = allCases.filter(
    (row) => !['Completed', 'Failed'].includes(row.Status)
  ).length
  const highCases = allCases.filter((row) => row.Level === 'High').length
  const latestCases = newest(
    allCases,
    (row) => row.ExtractedAt || row.RequestedAt
  )

  const allFlagged = rows(flagged.data).filter((row) => row.Level)
  const seriousFlagged = allFlagged.filter((row) =>
    ['Critical', 'High'].includes(row.Level)
  ).length
  const latestFlagged = newest(allFlagged, (row) => row.LastFlagged)

  const tenants = rows(status.data).filter((row) => row.Type === 'Tenant')
  const healthy = tenants.filter((row) => row.Health === '2 healthy')
  const attention = tenants.filter(
    (row) => !['2 healthy', 'Paused'].includes(row.Health)
  )
  const learning = tenants.filter((row) => row.Learning === 'Learning')

  const allPlaces = rows(places.data)
  const signIns = allPlaces.reduce(
    (total, place) => total + (Number(place.SignIns) || 0),
    0
  )
  const countries = new Set(
    allPlaces.map((place) => place.Country).filter(Boolean)
  ).size
  const markers = allPlaces.map((place) => {
    const users = [...rows(place.Users)].sort(
      (x, y) => (Number(y.SignIns) || 0) - (Number(x.SignIns) || 0)
    )
    return {
      position: [place.Latitude, place.Longitude],
      // plain elements: the popup is always light, whatever the app's theme
      popup: (
        <div style={{ minWidth: 260 }}>
          <div
            style={{
              fontWeight: 600,
              fontSize: 14,
              paddingBottom: 6,
              borderBottom: '2px solid #d0d5dd',
            }}
          >
            {counted(place.SignIns, 'sign-in', 'sign-ins')} from{' '}
            {counted(place.Accounts, 'account', 'accounts')}
            {place.Country ? ` (${place.Country})` : ''}
          </div>
          <ul
            ref={keepWheel}
            style={{
              listStyle: 'none',
              margin: 0,
              padding: 0,
              maxHeight: 240,
              overflowY: 'auto',
            }}
          >
            {users.map((user, index) => (
              <li
                key={user.UserPrincipalName}
                style={{
                  display: 'flex',
                  alignItems: 'center',
                  justifyContent: 'space-between',
                  gap: 12,
                  padding: '6px 4px 6px 0',
                  borderTop: index > 0 ? '1px solid #e4e7ec' : 'none',
                }}
              >
                <div style={{ minWidth: 0, overflowWrap: 'anywhere' }}>
                  <div style={{ fontWeight: 600 }}>
                    {user.UserPrincipalName}
                  </div>
                  {rows(user.Addresses).map((address) => (
                    <div
                      key={address}
                      style={{
                        color: '#667085',
                        fontSize: 12,
                        fontFamily: 'monospace',
                      }}
                    >
                      {address}
                    </div>
                  ))}
                </div>
                <div style={{ whiteSpace: 'nowrap', color: '#344054' }}>
                  {counted(user.SignIns, 'sign-in', 'sign-ins')}
                </div>
              </li>
            ))}
          </ul>
        </div>
      ),
    }
  })

  return (
    <Container maxWidth={false} sx={{ flexGrow: 1, py: 2 }}>
      <Grid container spacing={2}>
        <Grid size={{ xs: 12, lg: 8 }}>
          <Card sx={{ height: '100%' }}>
            <CardHeader
              title={
                <Box
                  sx={{ display: 'inline-flex', alignItems: 'center', gap: 1 }}
                >
                  <CippIcons.Public sx={{ fontSize: 20 }} />
                  <Typography variant="subtitle1">
                    Where accounts sign in from
                  </Typography>
                </Box>
              }
              action={
                !places.isLoading &&
                !places.isError && (
                  <Stack direction="row" spacing={1} sx={{ pt: 0.5, pr: 1 }}>
                    <Chip
                      size="small"
                      variant="outlined"
                      label={counted(allPlaces.length, 'place', 'places')}
                    />
                    <Chip
                      size="small"
                      variant="outlined"
                      label={counted(countries, 'country', 'countries')}
                    />
                    <Chip
                      size="small"
                      variant="outlined"
                      label={counted(signIns, 'sign-in', 'sign-ins')}
                    />
                  </Stack>
                )
              }
              sx={{ pb: 1 }}
            />
            <Divider />
            <CardContent>
              {places.isLoading ? (
                <Skeleton variant="rounded" height={MAP_HEIGHT} />
              ) : places.isError ? (
                <Typography
                  variant="body2"
                  color="error"
                  sx={{ py: 2, textAlign: 'center' }}
                >
                  {getCippError(places.error)}
                </Typography>
              ) : (
                <>
                  <CippMap
                    markers={markers}
                    zoom={2}
                    mapSx={{ height: `${MAP_HEIGHT}px`, width: '100%' }}
                  />
                  {markers.length === 0 && (
                    <Typography
                      variant="body2"
                      sx={{
                        color: 'text.secondary',
                        pt: 1.5,
                        textAlign: 'center',
                      }}
                    >
                      No sign-in locations are known yet. They show up once a
                      monitored tenant has been learned.
                    </Typography>
                  )}
                </>
              )}
            </CardContent>
          </Card>
        </Grid>

        <Grid size={{ xs: 12, lg: 4 }}>
          <OverviewCard
            icon={<CippIcons.TravelExplore sx={{ fontSize: 20 }} />}
            title="Latest cases"
            href={CASES}
            query={cases}
            empty="No cases yet. Start an investigation from the Cases tab."
            chips={
              <>
                <Chip
                  size="small"
                  variant="outlined"
                  label={counted(allCases.length, 'case', 'cases')}
                />
                <Chip
                  size="small"
                  color={highCases ? 'error' : 'success'}
                  variant={highCases ? 'filled' : 'outlined'}
                  label={`${highCases} High`}
                />
                {runningCases > 0 && (
                  <Chip
                    size="small"
                    color="info"
                    variant="outlined"
                    label={`${runningCases} running`}
                  />
                )}
              </>
            }
          >
            {rowList(
              latestCases.map((row) => (
                <OverviewRow
                  key={row.CaseId}
                  href={caseLink(row)}
                  title={row.UserPrincipalName || row.DisplayName}
                  detail={[
                    row.Tenant,
                    row.Status,
                    describeAge(row.ExtractedAt || row.RequestedAt),
                  ]
                    .filter(Boolean)
                    .join(' · ')}
                  chip={row.Level}
                  chipColor={levelColor[row.Level]}
                />
              ))
            )}
          </OverviewCard>
        </Grid>

        <Grid size={{ xs: 12, lg: 6 }}>
          <OverviewCard
            icon={<CippIcons.Flag sx={{ fontSize: 20 }} />}
            title="Latest flagged accounts"
            href={FLAGGED}
            query={flagged}
            empty="No accounts are flagged."
            chips={
              <>
                <Chip
                  size="small"
                  variant="outlined"
                  label={`${allFlagged.length} flagged`}
                />
                <Chip
                  size="small"
                  color={seriousFlagged ? 'error' : 'success'}
                  variant={seriousFlagged ? 'filled' : 'outlined'}
                  label={`${seriousFlagged} High or Critical`}
                />
              </>
            }
          >
            {rowList(
              latestFlagged.map((row) => (
                <OverviewRow
                  key={`${row.Tenant}-${row.UserPrincipalName}-${row.Start}`}
                  href={row.CaseId && row.UserId ? caseLink(row) : FLAGGED}
                  title={row.UserPrincipalName}
                  detail={[
                    row.Tenant,
                    rows(row.Findings)
                      .map((finding) => finding.Label)
                      .join(', '),
                    describeAge(row.LastFlagged),
                  ]
                    .filter(Boolean)
                    .join(' · ')}
                  chip={row.Level}
                  chipColor={levelColor[row.Level]}
                />
              ))
            )}
          </OverviewCard>
        </Grid>

        <Grid size={{ xs: 12, lg: 6 }}>
          <OverviewCard
            icon={<CippIcons.FactCheck sx={{ fontSize: 20 }} />}
            title="Monitored tenants"
            href={MONITORING}
            query={status}
            empty={
              tenants.length > 0
                ? 'Logs are coming in for every monitored tenant.'
                : 'No tenants are monitored yet. Add one on the Automated Monitoring tab.'
            }
            chips={
              <>
                <Chip
                  size="small"
                  color="success"
                  variant="outlined"
                  label={`${healthy.length} healthy`}
                />
                <Chip
                  size="small"
                  color={attention.length ? 'warning' : 'success'}
                  variant={attention.length ? 'filled' : 'outlined'}
                  label={`${attention.length} need attention`}
                />
                {learning.length > 0 && (
                  <Chip
                    size="small"
                    color="info"
                    variant="outlined"
                    label={`${learning.length} learning`}
                  />
                )}
              </>
            }
          >
            {rowList(
              attention
                .slice(0, 5)
                .map((row) => (
                  <OverviewRow
                    key={row.EntryId ?? row.Tenant}
                    href={MONITORING}
                    title={row.Tenant}
                    detail={
                      row.Conflict ||
                      `Sign-in log: ${row.ActiveDirectory ?? 'unknown'} · Exchange log: ${
                        row.Exchange ?? 'unknown'
                      }`
                    }
                    chip={row.Health}
                    chipColor="warning"
                  />
                ))
            )}
          </OverviewCard>
        </Grid>
      </Grid>
    </Container>
  )
}

Page.getLayout = (page) => (
  <DashboardLayout allTenantsSupport={true}>
    <TabbedLayout tabOptions={tabOptions}>{page}</TabbedLayout>
  </DashboardLayout>
)

export default Page
