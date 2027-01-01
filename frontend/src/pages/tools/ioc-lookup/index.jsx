import { useEffect, useRef, useState } from 'react'
import { useForm, useWatch } from 'react-hook-form'
import { Alert, Button, Stack, Typography } from '@mui/material'
import { Layout as DashboardLayout } from '../../../layouts/index'
import { CippTablePage } from '../../../components/CippComponents/CippTablePage.jsx'
import { CippOffCanvas } from '../../../components/CippComponents/CippOffCanvas'
import CippFormComponent from '../../../components/CippComponents/CippFormComponent'
import { CippFormTenantSelector } from '../../../components/CippComponents/CippFormTenantSelector'
import { CippApiResults } from '../../../components/CippComponents/CippApiResults'
import { CippIcons } from '../../../utils/icon-registry'
import { ApiPostCall } from '../../../api/ApiCall'
import {
  indicatorsFromJson,
  indicatorType,
  parseIndicatorText,
  summariseIndicators,
} from '../../../utils/ioc-indicators'

const queryKey = 'ListIocLookups'
const dayOptions = [1, 3, 7, 14, 30].map((days) => ({
  label: days === 1 ? 'Last 24 hours' : `Last ${days} days`,
  value: days,
}))
const dayMs = 24 * 60 * 60 * 1000
// days from the reported start until now, plus one so the search starts a day before it
const daysSince = (start) =>
  Math.ceil((Date.now() - Date.parse(start)) / dayMs) + 1
const showTime = (value) => value.replace('T', ' ').replace('Z', '')
const defaults = {
  Incident: null,
  Name: '',
  Indicators: '',
  Tenants: [],
  Days: dayOptions[2],
}

// Enter the indicators by hand or from a JSON file, pick the tenants and the period, and start
// the search. It runs in the background; the lookup appears in the table straight away.
const NewLookupDrawer = () => {
  const [visible, setVisible] = useState(false)
  const [importError, setImportError] = useState('')
  const formControl = useForm({ mode: 'onChange', defaultValues: defaults })
  const [text, tenants, incident] = useWatch({
    control: formControl.control,
    name: ['Indicators', 'Tenants', 'Incident'],
  })
  // picking a published incident fills in its name, indicators and a period that covers the
  // reported activity once, so they can all still be edited
  const filledFrom = useRef(null)
  const reported = incident?.addedFields ?? {}
  useEffect(() => {
    if (!incident?.value || filledFrom.current === incident.value) return
    filledFrom.current = incident.value
    formControl.setValue('Name', incident.label ?? '')
    formControl.setValue(
      'Indicators',
      (incident.addedFields?.indicators ?? []).join('\n'),
      { shouldDirty: true }
    )
    const start = incident.addedFields?.start
    if (start && !Number.isNaN(Date.parse(start))) {
      formControl.setValue(
        'Days',
        dayOptions.find((option) => option.value >= daysSince(start)) ??
          dayOptions[dayOptions.length - 1]
      )
    }
  }, [incident, formControl])
  const indicators = parseIndicatorText(text)
  const start = ApiPostCall({ relatedQueryKeys: [queryKey] })

  const handleClose = () => {
    setVisible(false)
    setImportError('')
    filledFrom.current = null
    start.reset()
    formControl.reset(defaults)
  }

  const handleImport = async (event) => {
    const file = event.target.files[0]
    event.target.value = null
    if (!file) return
    try {
      const imported = indicatorsFromJson(await file.text())
      if (imported.length === 0) {
        setImportError(
          `No indicators found in ${file.name}. The file should hold a list of indicators, or an "indicators" list.`
        )
        return
      }
      setImportError('')
      formControl.setValue(
        'Indicators',
        parseIndicatorText(`${text ?? ''}\n${imported.join('\n')}`).join('\n'),
        { shouldDirty: true }
      )
    } catch {
      setImportError(`${file.name} is not a valid JSON file.`)
    }
  }

  const handleStart = () => {
    const values = formControl.getValues()
    start.mutate({
      url: '/api/ExecIocLookup',
      data: {
        Action: 'Start',
        Name: values.Name,
        Indicators: indicators,
        Tenants: values.Tenants,
        Days: values.Days?.value ?? 7,
      },
    })
  }

  return (
    <>
      <Button
        variant="contained"
        startIcon={<CippIcons.TravelExplore />}
        onClick={() => setVisible(true)}
      >
        New lookup
      </Button>
      <CippOffCanvas
        title="New IOC lookup"
        visible={visible}
        onClose={handleClose}
        size="md"
        footer={
          <Stack spacing={2}>
            <CippApiResults apiObject={start} />
            <Stack
              direction="row"
              spacing={1}
              sx={{ justifyContent: 'flex-end' }}
            >
              <Button variant="outlined" onClick={handleClose}>
                Close
              </Button>
              <Button
                variant="contained"
                onClick={handleStart}
                disabled={
                  start.isPending ||
                  start.isSuccess ||
                  indicators.length === 0 ||
                  !(tenants?.length > 0)
                }
              >
                {start.isPending ? 'Starting lookup...' : 'Start lookup'}
              </Button>
            </Stack>
          </Stack>
        }
      >
        <Stack spacing={2}>
          <Typography variant="body2" color="text.secondary">
            Checks your tenants for the indicators from a vendor notice or
            advisory. The search runs in the background.
          </Typography>
          <CippFormComponent
            type="autoComplete"
            name="Incident"
            label="Start from a published incident"
            placeholder="Choose an incident, or enter indicators below"
            multiple={false}
            creatable={false}
            api={{
              url: '/api/ListIocCollection',
              queryKey: 'ListIocCollection',
              labelField: 'name',
              valueField: 'id',
              addedField: {
                indicators: 'indicators',
                summary: 'summary',
                start: 'start',
                end: 'end',
              },
            }}
            formControl={formControl}
          />
          {reported.summary && (
            <Alert severity="info">
              {reported.summary}
              {reported.start &&
                ` Reported activity: ${showTime(reported.start)}${reported.end ? ` to ${showTime(reported.end)}` : ''} UTC.`}
              {reported.start &&
                daysSince(reported.start) > 30 &&
                ' The sign-in log only goes back 30 days, so the start of this activity can no longer be searched there.'}
            </Alert>
          )}
          <CippFormComponent
            type="textField"
            name="Name"
            label="Name"
            placeholder="For example the vendor and date of the advisory"
            formControl={formControl}
          />
          <CippFormComponent
            type="textField"
            name="Indicators"
            label="Indicators, one per line"
            helperText="IP addresses, IPv4 ranges such as 102.206.48.0/22, user agents such as Python-urllib (add the version to match only that version), application ids, app names written as AppName: Foxit, and the start of user names written as UserName: zz."
            multiline
            rows={8}
            formControl={formControl}
          />
          <Stack
            direction="row"
            spacing={2}
            sx={{ alignItems: 'center', justifyContent: 'space-between' }}
          >
            <Typography variant="body2" color="text.secondary">
              {indicators.length === 0
                ? 'No indicators yet'
                : `Looking for ${summariseIndicators(indicators.map(indicatorType))}`}
            </Typography>
            <Button
              component="label"
              startIcon={<CippIcons.CloudUpload />}
              disabled={start.isPending}
            >
              Import from JSON
              <input
                hidden
                accept=".json,application/json"
                type="file"
                onChange={handleImport}
              />
            </Button>
          </Stack>
          {importError && <Alert severity="warning">{importError}</Alert>}
          <CippFormTenantSelector
            name="Tenants"
            label="Tenants to search"
            valueField="customerId"
            allTenants={true}
            formControl={formControl}
          />
          <CippFormComponent
            type="autoComplete"
            name="Days"
            label="How far back to search"
            options={dayOptions}
            multiple={false}
            creatable={false}
            disableClearable
            helperText="The sign-in log goes back 30 days and needs Microsoft Entra ID P1 or P2. Tenants without it are searched in the audit log only."
            formControl={formControl}
          />
        </Stack>
      </CippOffCanvas>
    </>
  )
}

const Page = () => {
  const actions = [
    {
      label: 'View results',
      icon: <CippIcons.Visibility />,
      link: '/tools/ioc-lookup/results?id=[Id]',
      multiPost: false,
    },
    {
      label: 'Search again',
      icon: <CippIcons.History />,
      type: 'POST',
      url: '/api/ExecIocLookup',
      data: { Action: '!Rerun', Id: 'Id' },
      confirmText:
        'Search the same tenants again for the indicators of [Name], over the last [Days] days? This adds a new lookup and keeps this one.',
      relatedQueryKeys: [queryKey],
      multiPost: false,
    },
    {
      label: 'Delete lookup',
      icon: <CippIcons.DeleteForever />,
      type: 'POST',
      url: '/api/ExecIocLookup',
      data: { Action: '!Delete', Id: 'Id' },
      confirmText: 'Delete the lookup [Name] and its matches permanently?',
      relatedQueryKeys: [queryKey],
      multiPost: false,
    },
  ]

  return (
    <CippTablePage
      title="IOC Lookup"
      apiUrl="/api/ListIocLookups"
      apiData={{ InvalidateCIPPCache: true }}
      queryKey={queryKey}
      actions={actions}
      cardButton={<NewLookupDrawer />}
      simpleColumns={[
        'Name',
        'Outcome',
        'LookedFor',
        'Status',
        'StartedDateTime',
        'RequestedBy',
      ]}
      offCanvas={{
        extendedInfoFields: [
          'Name',
          'Outcome',
          'Status',
          'LookedFor',
          'Indicators',
          'TenantsSearched',
          'SearchStartDate',
          'SearchEndDate',
          'StartedDateTime',
          'RequestedBy',
        ],
        actions: actions,
      }}
    />
  )
}

Page.getLayout = (page) => (
  <DashboardLayout usesTenant={false}>{page}</DashboardLayout>
)

export default Page
