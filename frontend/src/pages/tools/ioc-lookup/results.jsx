import { useEffect } from 'react'
import { useRouter } from 'next/router'
import { useQueryClient } from '@tanstack/react-query'
import {
  Alert,
  AlertTitle,
  Box,
  Button,
  Container,
  SvgIcon,
  Typography,
} from '@mui/material'
import { Stack } from '@mui/system'
import { Layout as DashboardLayout } from '../../../layouts/index'
import { CippHead } from '../../../components/CippComponents/CippHead'
import { CippInfoBar } from '../../../components/CippCards/CippInfoBar'
import { CippBannerListCard } from '../../../components/CippCards/CippBannerListCard'
import { CippPropertyListCard } from '../../../components/CippCards/CippPropertyListCard'
import CippFormSkeleton from '../../../components/CippFormPages/CippFormSkeleton'
import { CippIcons } from '../../../utils/icon-registry'
import { ApiGetCall } from '../../../api/ApiCall'
import { IocLookupReportButton } from '../../../components/CippPdf/IocLookupReportButton'
import { iocChecks, iocChecksFor } from '../../../utils/ioc-indicators'

const rows = (data) => (Array.isArray(data) ? data : [])
const counted = (count, singular, plural) =>
  `${count} ${count === 1 ? singular : plural}`
const sum = (list, field) =>
  list.reduce((total, row) => total + (Number(row[field]) || 0), 0)
const levelColor = {
  'Activity found': 'error.main',
  'App installed': 'warning.main',
  'Attempts only': 'warning.main',
}
const typeLabels = {
  IP: 'IP addresses',
  Range: 'IP ranges',
  UserAgent: 'Programs (user agents)',
  AppId: 'Apps',
  AppName: 'Apps by name',
  UserName: 'Accounts by name',
}

const Page = () => {
  const router = useRouter()
  const id = router.query.id
  const queryClient = useQueryClient()
  // a lookup keeps changing while it runs: drop what was loaded when leaving, so coming back loads it fresh
  useEffect(
    () => () =>
      queryClient.removeQueries({
        predicate: (query) =>
          String(query.queryKey[0]).startsWith('ListIocLookups-'),
      }),
    [queryClient]
  )

  const tenantsRequest = ApiGetCall({
    url: '/api/ListIocLookups',
    data: { Id: id, View: 'Tenants', InvalidateCIPPCache: true },
    queryKey: `ListIocLookups-tenants-${id}`,
    waiting: !!id,
    refetchInterval: (query) =>
      rows(query.state.data).some(
        (row) => !['Done', 'Failed'].includes(row.Status)
      )
        ? 10000
        : false,
  })
  const searched = rows(tenantsRequest.data)
  const waitingFor = searched.filter(
    (row) => !['Done', 'Failed'].includes(row.Status)
  ).length

  const lookupRequest = ApiGetCall({
    url: '/api/ListIocLookups',
    data: { InvalidateCIPPCache: true },
    queryKey: 'ListIocLookups-results',
    waiting: !!id,
  })
  const eventsRequest = ApiGetCall({
    url: '/api/ListIocLookups',
    data: { Id: id, InvalidateCIPPCache: true },
    queryKey: `ListIocLookups-events-${id}`,
    waiting: !!id,
    refetchInterval: waitingFor > 0 ? 10000 : false,
  })

  const lookup = rows(lookupRequest.data).find((row) => row.Id === id)
  const isLoading = lookupRequest.isLoading || tenantsRequest.isLoading
  const isError = lookupRequest.isError || tenantsRequest.isError
  const events = rows(eventsRequest.data)
  const indicators = rows(lookup?.IndicatorDetails)

  const affected = searched.filter((row) => row.Level)
  const active = affected.filter((row) => row.Level === 'Activity found')
  const period = lookup
    ? `${new Date(lookup.SearchStartDate).toLocaleDateString()} to ${new Date(
        lookup.SearchEndDate
      ).toLocaleDateString()}`
    : ''

  const infoBar = [
    {
      icon: <CippIcons.Business />,
      name: 'Tenants searched',
      data:
        waitingFor > 0
          ? `${searched.length - waitingFor} of ${searched.length}`
          : searched.length,
    },
    {
      icon: <CippIcons.Warning />,
      name: 'Tenants with findings',
      data: affected.length,
      color: affected.length > 0 ? 'error' : 'success',
    },
    {
      icon: <CippIcons.Person />,
      name: 'Accounts with activity',
      data: sum(searched, 'AccountsReached'),
    },
    {
      icon: <CippIcons.Apps />,
      name: 'Listed apps installed',
      data: sum(searched, 'AppsInstalled'),
    },
  ]

  const findingItems =
    affected.length > 0
      ? [...active, ...affected.filter((row) => !active.includes(row))].map(
          (row) => ({
            id: row.Tenant,
            cardLabelBox: { cardLabelBoxHeader: <CippIcons.Business /> },
            text: row.Tenant,
            subtext: row.Finding,
            statusText: row.Level,
            statusColor: levelColor[row.Level],
            table: {
              title: 'What happened',
              hideTitle: true,
              data: events.filter((event) => event.Tenant === row.Tenant),
              isFetching: eventsRequest.isFetching,
              refreshFunction: () => eventsRequest.refetch(),
              actions: [
                {
                  label: 'Start NHI compromise investigation',
                  icon: <CippIcons.TravelExplore />,
                  link: '/tenant/administration/nhi/case?servicePrincipalId=[ServicePrincipalId]&tenantFilter=[Tenant]&start=true',
                  multiPost: false,
                  condition: (row) => !!row.ServicePrincipalId,
                },
              ],
              simpleColumns: [
                'EventDateTime',
                'Source',
                'Operation',
                'Account',
                'Result',
                'Address',
                'Country',
                'Detail',
                'Indicator',
              ],
            },
          })
        )
      : [
          {
            id: 'none',
            cardLabelBox: { cardLabelBoxHeader: <CippIcons.CheckCircle /> },
            text: waitingFor > 0 ? 'Nothing found so far' : 'Nothing found',
            subtext:
              'No tenant had a sign-in, activity or app matching these indicators.',
            statusText: waitingFor > 0 ? 'Searching' : 'Clear',
            statusColor: waitingFor > 0 ? 'info.main' : 'success.main',
            propertyItems: [],
          },
        ]

  const checkItems = iocChecksFor(indicators.map((row) => row.Type)).map(
    (name) => {
      const results = searched
        .map((row) => ({
          Tenant: row.Tenant,
          ...rows(row.Checks).find((check) => check.Check === name),
        }))
        .filter((row) => row.Check)
      const problems = results.filter((row) => row.Status !== 'Done')
      const complete = results.length - problems.length
      return {
        id: name,
        cardLabelBox: {
          cardLabelBoxHeader:
            problems.length > 0 ? (
              <CippIcons.Warning />
            ) : (
              <CippIcons.CheckCircle />
            ),
        },
        text: iocChecks[name].title,
        subtext: iocChecks[name].how,
        statusText: `Checked in ${complete} of ${counted(searched.length, 'tenant', 'tenants')}`,
        statusColor:
          problems.length > 0
            ? 'warning.main'
            : complete === searched.length
              ? 'success.main'
              : 'info.main',
        ...(problems.length > 0
          ? {
              table: {
                title: 'Tenants where this could not be checked completely',
                data: problems.map((row) => ({
                  Tenant: row.Tenant,
                  Reason: row.Note,
                })),
                simpleColumns: ['Tenant', 'Reason'],
              },
            }
          : {
              propertyItems: [
                {
                  label: 'Result',
                  value:
                    complete === searched.length
                      ? 'This check was completed in every tenant.'
                      : 'This check is still running in some tenants.',
                },
              ],
            }),
      }
    }
  )

  const lookupItems = lookup
    ? [
        { label: 'Period searched', value: period },
        {
          label: 'Tenants',
          value: counted(lookup.TenantsSearched, 'tenant', 'tenants'),
        },
        {
          label: 'Started',
          value: new Date(lookup.StartedDateTime).toLocaleString(),
        },
        { label: 'Started by', value: lookup.RequestedBy || 'Unknown' },
        ...Object.keys(typeLabels)
          .map((type) => ({
            label: typeLabels[type],
            value: indicators
              .filter((row) => row.Type === type)
              .map((row) => row.Value)
              .join(', '),
          }))
          .filter((item) => item.value),
      ]
    : []

  return (
    <Box sx={{ flexGrow: 1 }}>
      <CippHead title={lookup?.Name ?? 'IOC Lookup'} noTenant />
      <Container maxWidth={false}>
        <Stack spacing={2}>
          <Stack
            direction="row"
            sx={{ alignItems: 'center', justifyContent: 'space-between' }}
          >
            <Button
              color="inherit"
              onClick={() => router.back()}
              startIcon={
                <SvgIcon fontSize="small">
                  <CippIcons.ArrowBack />
                </SvgIcon>
              }
            >
              Back
            </Button>
            <IocLookupReportButton lookupId={id} tenants={searched} />
          </Stack>
          {isLoading && <CippFormSkeleton layout={[1, 1, 1]} />}

          {isError && (
            <CippPropertyListCard
              title="Error"
              propertyItems={[
                { label: 'Error', value: 'Failed to load this lookup' },
              ]}
            />
          )}

          {!isLoading && !isError && !!id && !lookup && (
            <Alert severity="info">
              <AlertTitle>This lookup no longer exists</AlertTitle>
              It may have been deleted. Start a new one from the IOC Lookup
              page.
            </Alert>
          )}

          {lookup && !isError && (
            <>
              <Typography variant="h4">{lookup.Name}</Typography>
              <Typography variant="body2" sx={{ color: 'text.secondary' }}>
                Looked for {lookup.LookedFor} in{' '}
                {counted(lookup.TenantsSearched, 'tenant', 'tenants')}, {period}
                .
              </Typography>
              {waitingFor > 0 && (
                <Alert severity="info">
                  <AlertTitle>Still searching</AlertTitle>
                  {counted(waitingFor, 'tenant is', 'tenants are')} not finished
                  yet. This page updates by itself and shows what has been found
                  so far.
                </Alert>
              )}
              <CippInfoBar
                data={infoBar}
                isFetching={tenantsRequest.isLoading}
              />

              <Typography variant="h6">What we found</Typography>
              <CippBannerListCard
                isFetching={tenantsRequest.isLoading}
                items={findingItems}
                isCollapsible={affected.length > 0}
              />

              <Typography variant="h6">What we checked, and how</Typography>
              <CippBannerListCard
                isFetching={tenantsRequest.isLoading}
                items={checkItems}
                isCollapsible={true}
              />

              <CippPropertyListCard
                title="What we looked for"
                propertyItems={lookupItems}
                isFetching={lookupRequest.isLoading}
                showDivider={false}
              />
            </>
          )}
        </Stack>
      </Container>
    </Box>
  )
}

Page.getLayout = (page) => (
  <DashboardLayout usesTenant={false}>{page}</DashboardLayout>
)

export default Page
