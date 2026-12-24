import { useState } from 'react'
import {
  Alert,
  Box,
  Button,
  Chip,
  Paper,
  Stack,
  Typography,
} from '@mui/material'
import { ApiPostCall } from '../../api/ApiCall'
import { useSettings } from '../../hooks/use-settings'
import { CippIcons } from '../../utils/icon-registry'
import { isMultiTenant } from '../../utils/tenant-selection'
import {
  describeCondition,
  formToAudienceRule,
} from '../../utils/audience-rule'
import { CippApiResults } from './CippApiResults'
import { CippDataTable } from '../CippTable/CippDataTable'

// The column shown next to each object's name in the preview.
const DETAIL_FIELD = {
  users: 'userPrincipalName',
  devices: 'operatingSystem',
  groups: 'mail',
}

const asList = (value) =>
  value === undefined || value === null ? [] : [].concat(value)

// Why one previewed user is in or out, from the top-level conditions they fail.
export const previewReason = (user, rule, labels) => {
  const failed = asList(user.failed)
  if (user.pinned) return 'Always included'
  if (labels.length === 0) return 'Not named'
  if (user.member) {
    return rule.match === 'any' && labels.length > 1
      ? `Meets: ${labels.filter((_, i) => !failed.includes(i)).join('; ')}`
      : 'Meets every condition'
  }
  return rule.match === 'any'
    ? 'Meets none of the conditions'
    : `Does not meet: ${failed.map((i) => labels[i]).join('; ')}`
}

// With a saved audience's rules to compare with, what each object's membership does.
export const previewChange = (object) =>
  object.member
    ? object.before
      ? 'Stays'
      : 'Joins'
    : object.before
      ? 'Leaves'
      : 'Not included'

// One member type's result: how many match, how many meet each top-level condition, and why each is in or out.
const PreviewSection = ({
  type,
  label,
  section,
  rule,
  properties,
  audiences,
}) => {
  if (section.Removed) {
    return (
      <Stack direction="row" spacing={1} sx={{ alignItems: 'center' }}>
        <Typography variant="subtitle1">{label}</Typography>
        <Chip
          size="small"
          color="warning"
          label={`${section.BeforeCount} → 0: all ${section.Leaving} would leave`}
        />
      </Stack>
    )
  }
  const compared = section.BeforeCount !== undefined
  const detail = DETAIL_FIELD[type]
  const typeProperties = properties.filter((p) =>
    (p.objectTypes ?? ['users']).includes(type)
  )
  const labels = (rule?.conditions ?? []).map((c) =>
    describeCondition(c, typeProperties, audiences)
  )
  const counts = asList(section.ConditionCounts)
  const rows = asList(section.Objects).map((object) => ({
    displayName: object.displayName,
    [detail]: object[detail],
    ...(compared
      ? { change: previewChange(object) }
      : { inAudience: object.member === true }),
    why: previewReason(object, rule ?? {}, labels),
  }))
  return (
    <Stack spacing={1}>
      <Stack direction="row" spacing={1} sx={{ alignItems: 'center' }}>
        <Typography variant="subtitle1">{label}</Typography>
        <Chip
          size="small"
          color="primary"
          label={
            compared
              ? `${section.BeforeCount} → ${section.Count} of ${section.Total}`
              : `${section.Count} of ${section.Total}`
          }
        />
        {compared && (
          <Typography variant="body2" sx={{ color: 'text.secondary' }}>
            {section.Joining} joining, {section.Leaving} leaving
          </Typography>
        )}
      </Stack>
      {labels.map((text, i) => (
        <Typography key={i} variant="body2">
          {text}:{' '}
          <Box component="span" sx={{ color: 'text.secondary' }}>
            {counts[i] ?? 0}
          </Box>
        </Typography>
      ))}
      {section.Total > rows.length && (
        <Typography variant="caption" sx={{ color: 'text.secondary' }}>
          Showing the first {rows.length} of {section.Total},{' '}
          {compared ? 'changes first' : 'members first'}.
        </Typography>
      )}
      <CippDataTable
        title={label}
        noCard={true}
        data={rows}
        simpleColumns={[
          'displayName',
          detail,
          compared ? 'change' : 'inAudience',
          'why',
        ]}
      />
    </Stack>
  )
}

const MEMBER_TYPES = [
  { value: 'users', label: 'Users' },
  { value: 'devices', label: 'Devices' },
  { value: 'groups', label: 'Groups' },
]
// Owners are users, shown after the member types.
const SECTIONS = [...MEMBER_TYPES, { value: 'owners', label: 'Owners' }]
const DETAIL_TYPE = { owners: 'users' }
const optionNames = (options) =>
  (options ?? [])
    .map((o) => (o && typeof o === 'object' ? o.value : o))
    .filter((name) => `${name ?? ''}`.trim())

// Runs the rules being edited against the selected tenant's cached data, without saving or changing anything.
export const CippAudiencePreview = ({
  formControl,
  properties = [],
  audiences = [],
  audienceId,
  include,
  pinned = false,
}) => {
  const { currentTenant } = useSettings()
  const singleTenant = Boolean(currentTenant) && !isMultiTenant(currentTenant)
  const preview = ApiPostCall({})
  const sections = preview.data?.data?.Sections
  // The rules as they were when the preview ran, so the reasons match the result even after further edits.
  const [ranRules, setRanRules] = useState(null)

  const run = () => {
    const rules = Object.fromEntries(
      MEMBER_TYPES.filter((t) => include?.[t.value]).map((t) => [
        t.value,
        formToAudienceRule(
          formControl.getValues(`rules.${t.value}`),
          properties.filter((p) =>
            (p.objectTypes ?? ['users']).includes(t.value)
          )
        ),
      ])
    )
    const userProperties = properties.filter((p) =>
      (p.objectTypes ?? ['users']).includes('users')
    )
    const ownerRules = formControl.getValues('ownerRulesOn')
      ? formToAudienceRule(formControl.getValues('ownerRules'), userProperties)
      : null
    setRanRules({ ...rules, owners: ownerRules })
    preview.mutate({
      url: '/api/ExecAudiencePreview',
      data: {
        tenantFilter: currentTenant,
        audienceId,
        rules,
        alwaysInclude: optionNames(formControl.getValues('alwaysInclude')),
        ownerList: optionNames(formControl.getValues('ownerList')),
        ownerRules,
      },
    })
  }

  return (
    <Paper variant="outlined" sx={{ p: 2 }}>
      <Typography variant="h6" sx={{ mb: 1 }}>
        Preview
      </Typography>
      {!singleTenant ? (
        <Alert severity="info">
          Select a single tenant at the top of the page to preview who this
          audience includes there.
        </Alert>
      ) : (
        <Stack spacing={2}>
          <Typography variant="body2" sx={{ color: 'text.secondary' }}>
            Who the rules include in {currentTenant}, from cached data.
          </Typography>
          <Box>
            <Button
              variant="contained"
              startIcon={<CippIcons.Search />}
              disabled={
                preview.isPending ||
                properties.length === 0 ||
                (!pinned && !MEMBER_TYPES.some((t) => include?.[t.value]))
              }
              onClick={run}
            >
              Preview
            </Button>
          </Box>
          <CippApiResults apiObject={preview} />
          {sections &&
            SECTIONS.filter((t) => sections[t.value]).map((t) => (
              <PreviewSection
                key={t.value}
                type={DETAIL_TYPE[t.value] ?? t.value}
                label={t.label}
                section={sections[t.value]}
                rule={ranRules?.[t.value]}
                properties={properties}
                audiences={audiences}
              />
            ))}
        </Stack>
      )}
    </Paper>
  )
}

export default CippAudiencePreview
