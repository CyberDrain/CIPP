import { useId, useMemo, useState } from 'react'
import { CippIcons } from '../../utils/icon-registry'
import {
  Accordion,
  AccordionDetails,
  AccordionSummary,
  Alert,
  Button,
  Chip,
  IconButton,
  Tooltip,
  Stack,
  Typography,
} from '@mui/material'
import { Grid } from '@mui/system'
import { useForm, useFormState, useWatch } from 'react-hook-form'
import { CippOffCanvas } from './CippOffCanvas'
import CippFormComponent from './CippFormComponent'
import { CippFormTenantSelector } from './CippFormTenantSelector'
import { CippApiResults } from './CippApiResults'
import { ApiGetCall, ApiPostCall } from '../../api/ApiCall'
import { useSettings } from '../../hooks/use-settings'

const defaultValues = { templates: [], tenantID: [] }

const countLabel = (count, label, plural = `${label}s`) =>
  `${count} ${count === 1 ? label : plural}`

const entryTypes = {
  Sender: ['sender'],
  Url: ['URL/IPv4 entry', 'URL/IPv4 entries'],
  IP: ['IPv6 entry', 'IPv6 entries'],
  FileHash: ['file hash', 'file hashes'],
}

const previewEntries = (entries) => {
  const values = Array.isArray(entries)
    ? entries
    : String(entries ?? '').split(/[,;]/)
  const unique = new Map()
  for (const value of values) {
    const entry = value.trim()
    const key = entry.toLowerCase()
    if (entry && !unique.has(key)) unique.set(key, entry)
  }
  return [...unique.values()]
}

const expiryLabel = (row) => {
  if (row.NoExpiration) return 'Never expires'
  if (row.RemoveAfter) return 'Removed 45 days after last use'
  // Microsoft documents the IPv6 portal default, but not omission in PowerShell.
  if (row.listType === 'IP') return 'Expiry not specified'
  return row.listMethod === 'Block'
    ? 'Expires after 30 days'
    : 'Removed 45 days after last use'
}

const combineEntries = (rows) => {
  const entries = new Map()
  for (const row of rows) {
    for (const value of row.entries) {
      const key = `${row.listType}:${value.toLowerCase()}`
      if (!entries.has(key)) {
        entries.set(key, { key, value, type: row.listType, sources: [] })
      }
      entries.get(key).sources.push(row)
    }
  }
  return [...entries.values()].sort(
    (a, b) =>
      String(a.type).localeCompare(String(b.type)) ||
      a.value.localeCompare(b.value)
  )
}

const CombinedEntries = ({ entries }) => (
  <Stack
    component="ul"
    spacing={1}
    sx={{ width: '100%', m: 0, p: 0, listStyle: 'none' }}
  >
    {entries.map(({ key, value, type, sources }) => {
      const action = sources[0].listMethod
      const conflict = sources.some((source) => source.listMethod !== action)
      return (
        <Stack component="li" key={key} sx={{ overflowWrap: 'anywhere' }}>
          <Stack
            useFlexGap
            direction="row"
            sx={{ alignItems: 'center', flexWrap: 'wrap', gap: 1 }}
          >
            <Chip
              size="small"
              color={
                conflict ? 'warning' : action === 'Block' ? 'error' : 'success'
              }
              label={conflict ? 'Allow / Block conflict' : action}
            />
            <Typography variant="body2" sx={{ flex: '1 1 160px' }}>
              {value}
            </Typography>
            <Typography variant="caption" color="text.secondary">
              {{ Url: 'URL/IPv4', IP: 'IPv6', FileHash: 'File hash' }[type] ??
                type}
            </Typography>
          </Stack>
          {sources.map((source) => (
            <Typography
              key={source.GUID}
              variant="caption"
              color="text.secondary"
            >
              {source.templateName} &middot;{' '}
              {conflict && `${source.listMethod} \u00b7 `}
              {expiryLabel(source)}
            </Typography>
          ))}
        </Stack>
      )
    })}
  </Stack>
)

const TemplatePreview = ({ templates, control }) => {
  const previewId = useId()
  const tenants = useWatch({ control, name: 'tenantID' }) ?? []
  const [expanded, setExpanded] = useState([templates[0].GUID])
  const rows = useMemo(
    () =>
      templates.map((row) => ({
        ...row,
        entries: previewEntries(row.entries),
      })),
    [templates]
  )
  // Preserve deliberate Collapse all, but replace a removed open panel.
  const remaining = expanded.filter((id) => rows.some((row) => row.GUID === id))
  if (remaining.length !== expanded.length) {
    setExpanded(remaining.length ? remaining : [rows[0].GUID])
  }

  const [byTemplate, setByTemplate] = useState(false)
  const combined = rows.length > 1 && !byTemplate
  const entries = useMemo(() => combineEntries(rows), [rows])
  const total = entries.length
  const tenantLabel = tenants.some((tenant) => tenant?.value === 'AllTenants')
    ? 'All tenants'
    : tenants.length
      ? countLabel(tenants.length, 'tenant')
      : 'No tenants selected'
  const allExpanded = rows.every((row) => expanded.includes(row.GUID))

  return (
    <Stack spacing={1}>
      <Stack
        direction="row"
        sx={{ alignItems: 'center', justifyContent: 'space-between' }}
      >
        <Typography component="p" variant="subtitle2">
          Template preview
        </Typography>
        {rows.length > 1 && (
          <Button
            size="small"
            sx={{ minWidth: '8rem' }}
            onClick={() => setByTemplate(!byTemplate)}
          >
            {combined ? 'By template' : 'Combined list'}
          </Button>
        )}
      </Stack>
      <Stack
        useFlexGap
        direction="row"
        sx={{
          alignItems: 'center',
          justifyContent: 'space-between',
          flexWrap: 'wrap',
        }}
      >
        <Typography aria-live="polite" variant="body2" color="text.secondary">
          {countLabel(rows.length, 'template')} · {total} unique{' '}
          {total === 1 ? 'entry' : 'entries'} · {tenantLabel}
        </Typography>
        {rows.length > 1 && !combined && (
          <Button
            size="small"
            onClick={() =>
              setExpanded(allExpanded ? [] : rows.map((row) => row.GUID))
            }
          >
            {allExpanded ? 'Collapse all' : 'Expand all'}
          </Button>
        )}
      </Stack>
      {combined ? (
        <CombinedEntries entries={entries} />
      ) : (
        <div>
          {rows.map((row) => (
            <Accordion
              key={row.GUID}
              disableGutters
              slotProps={{ heading: { component: 'h6' } }}
              expanded={expanded.includes(row.GUID)}
              onChange={(_, open) =>
                setExpanded((ids) =>
                  open
                    ? [...ids, row.GUID]
                    : ids.filter((id) => id !== row.GUID)
                )
              }
            >
              <AccordionSummary
                id={`${previewId}-${row.GUID}-heading`}
                aria-controls={`${previewId}-${row.GUID}-panel`}
                expandIcon={<CippIcons.ExpandMore />}
                sx={{
                  '& .MuiAccordionSummary-content': {
                    alignItems: 'center',
                    gap: 1,
                    flexWrap: 'wrap',
                  },
                }}
              >
                <Chip
                  size="small"
                  color={row.listMethod === 'Block' ? 'error' : 'success'}
                  label={row.listMethod}
                />
                <Typography
                  component="span"
                  variant="subtitle2"
                  sx={{ flex: '1 1 140px', overflowWrap: 'anywhere' }}
                >
                  {row.templateName}
                </Typography>
                <Typography
                  component="span"
                  variant="caption"
                  color="text.secondary"
                  sx={{ mr: 1 }}
                >
                  {countLabel(
                    row.entries.length,
                    ...(entryTypes[row.listType] ?? ['entry', 'entries'])
                  )}
                </Typography>
              </AccordionSummary>
              <AccordionDetails sx={{ overflowWrap: 'anywhere' }}>
                <Typography
                  component="ul"
                  variant="body2"
                  sx={{ maxHeight: 200, overflowY: 'auto', pl: 2.5, mb: 1 }}
                >
                  {row.entries.map((entry) => (
                    <li key={entry}>{entry}</li>
                  ))}
                </Typography>
                <Typography variant="caption" color="text.secondary">
                  {expiryLabel(row)}
                  {row.notes && ` · ${row.notes}`}
                </Typography>
              </AccordionDetails>
            </Accordion>
          ))}
        </div>
      )}
    </Stack>
  )
}

// Pass `template` (a template row) with drawerVisible/setDrawerVisible to deploy that one template
// from a table action; without it the drawer renders its own button and a template picker.
export const CippTenantAllowBlockListDeployDrawer = ({
  buttonText = 'Deploy Template',
  requiredPermissions = [],
  PermissionButton = Button,
  template = null,
  drawerVisible: controlledDrawerVisible,
  setDrawerVisible: controlledSetDrawerVisible,
}) => {
  const [internalDrawerVisible, internalSetDrawerVisible] = useState(false)
  const controlled = controlledDrawerVisible !== undefined
  const drawerVisible = controlled
    ? controlledDrawerVisible
    : internalDrawerVisible
  const setDrawerVisible = controlled
    ? controlledSetDrawerVisible
    : internalSetDrawerVisible
  const [deployedNames, setDeployedNames] = useState([])
  const currentTenant = useSettings().currentTenant

  const formControl = useForm({ mode: 'onChange', defaultValues })
  const { isValid } = useFormState({ control: formControl.control })

  const templateList = ApiGetCall({
    url: '/api/ListTenantAllowBlockListTemplates',
    queryKey: 'ListTenantAllowBlockListTemplates-deploy',
    waiting: drawerVisible && !template,
  })
  const templateRows = useMemo(
    () => (Array.isArray(templateList.data) ? templateList.data : []),
    [templateList.data]
  )
  const templateOptions = useMemo(
    () =>
      templateRows.map((row) => ({
        label: `${row.templateName} (${row.listType} ${row.listMethod})`,
        value: row.GUID,
      })),
    [templateRows]
  )

  const deploy = ApiPostCall({
    relatedQueryKeys: ['ListTenantAllowBlockList*'],
  })

  // One response per template comes back; prefix each line with the template it belongs to.
  const namedData = useMemo(() => {
    if (!Array.isArray(deploy.data)) return deploy.data
    return deploy.data.map((response, index) => ({
      Results: (Array.isArray(response?.Results)
        ? response.Results
        : [response?.Results]
      ).map((result) => ({
        ...(typeof result === 'object' ? result : {}),
        resultText: `${deployedNames[index]}: ${typeof result === 'string' ? result : result?.resultText}`,
      })),
    }))
  }, [deploy.data, deployedNames])

  const pickedTemplates = useWatch({
    control: formControl.control,
    name: 'templates',
  })
  const selected = useMemo(
    () =>
      template
        ? [template]
        : templateRows.filter((row) =>
            (pickedTemplates ?? []).some((option) => option.value === row.GUID)
          ),
    [template, templateRows, pickedTemplates]
  )

  const missingTemplates = (pickedTemplates ?? []).filter(
    (option) => !templateRows.some((row) => row.GUID === option.value)
  )

  const handleSubmit = formControl.handleSubmit((values) => {
    setDeployedNames(selected.map((row) => row.templateName))
    deploy.mutate({
      url: '/api/AddTenantAllowBlockList',
      bulkRequest: true,
      data: selected.map((row) => ({
        tenantID: values.tenantID,
        entries: row.entries,
        listType: row.listType,
        listMethod: row.listMethod,
        notes: row.notes,
        NoExpiration: row.NoExpiration,
        RemoveAfter: row.RemoveAfter,
      })),
    })
  })

  const handleCloseDrawer = () => {
    setDrawerVisible(false)
    formControl.reset(defaultValues)
    deploy.reset()
  }

  return (
    <>
      {!controlled && (
        <PermissionButton
          {...(PermissionButton !== Button ? { requiredPermissions } : {})}
          onClick={() => setDrawerVisible(true)}
          startIcon={<CippIcons.RocketLaunch />}
        >
          {buttonText}
        </PermissionButton>
      )}

      <CippOffCanvas
        title={
          template
            ? `Deploy ${template.templateName}`
            : 'Deploy Tenant Allow/Block List Template'
        }
        visible={drawerVisible}
        onClose={handleCloseDrawer}
        size="md"
        footer={
          <Stack spacing={2}>
            <CippApiResults apiObject={{ ...deploy, data: namedData }} />
            <div
              style={{
                display: 'flex',
                gap: '8px',
                justifyContent: 'flex-start',
              }}
            >
              <Button
                variant="contained"
                color="primary"
                onClick={handleSubmit}
                disabled={
                  deploy.isPending ||
                  !isValid ||
                  (!template &&
                    (templateList.isFetching ||
                      templateList.isError ||
                      missingTemplates.length > 0))
                }
              >
                {deploy.isPending
                  ? 'Deploying...'
                  : deploy.isSuccess
                    ? 'Deploy Again'
                    : 'Deploy'}
              </Button>
              <Button variant="outlined" onClick={handleCloseDrawer}>
                Close
              </Button>
            </div>
          </Stack>
        }
      >
        <Grid container spacing={2}>
          {!template && (
            <Grid
              size={{ xs: 12 }}
              container
              spacing={1}
              sx={{ alignItems: 'center' }}
            >
              <Grid size="grow">
                <CippFormComponent
                  type="autoComplete"
                  label="Select Templates"
                  name="templates"
                  formControl={formControl}
                  multiple={true}
                  creatable={false}
                  isFetching={templateList.isFetching}
                  options={templateOptions}
                  validators={{
                    validate: (value) =>
                      value?.length > 0 || 'Select at least one template',
                  }}
                />
              </Grid>
              <Grid size="auto">
                <Tooltip title="Refresh templates">
                  <span>
                    <IconButton
                      aria-label="Refresh templates"
                      disabled={templateList.isFetching || deploy.isPending}
                      onClick={() => templateList.refetch()}
                    >
                      <CippIcons.Refresh />
                    </IconButton>
                  </span>
                </Tooltip>
              </Grid>
              {templateList.isError && (
                <Grid size={12}>
                  <Alert severity="error">
                    Could not load templates. Try refreshing again.
                  </Alert>
                </Grid>
              )}
              {templateList.isSuccess && missingTemplates.length > 0 && (
                <Grid size={12}>
                  <Alert severity="warning">
                    Remove unavailable templates before deploying:{' '}
                    {missingTemplates.map((option) => option.label).join(', ')}
                  </Alert>
                </Grid>
              )}
            </Grid>
          )}
          <Grid size={{ xs: 12 }}>
            <CippFormTenantSelector
              formControl={formControl}
              label="Select Tenants"
              name="tenantID"
              type="multiple"
              preselectedEnabled={currentTenant !== 'AllTenants'}
              allTenants={true}
              validators={{
                validate: (value) =>
                  value?.length > 0 || 'Select at least one tenant',
              }}
            />
          </Grid>
          <Grid size={{ xs: 12 }}>
            <Alert severity="info">
              Entries a tenant already has are left as they are. An entry that
              exists with the opposite action is not changed and is reported as
              a warning.
            </Alert>
          </Grid>
          {selected.length > 0 && (
            <Grid size={{ xs: 12 }}>
              <TemplatePreview
                templates={selected}
                control={formControl.control}
              />
            </Grid>
          )}
        </Grid>
      </CippOffCanvas>
    </>
  )
}

export default CippTenantAllowBlockListDeployDrawer
