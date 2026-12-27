import { Alert, Box, Divider, Stack, Typography } from '@mui/material'
import { Grid } from '@mui/system'
import { useEffect, useMemo, useRef } from 'react'
import { useWatch } from 'react-hook-form'
import CippFormComponent from '../CippComponents/CippFormComponent'
import { CippAudienceRuleBuilder } from '../CippComponents/CippAudienceRuleBuilder'
import { CippAudiencePreview } from '../CippComponents/CippAudiencePreview'
import {
  audienceRuleToForm,
  formToAudienceRule,
} from '../../utils/audience-rule'
import audiencePresets from '../../data/audiencePresets.json'

const optionValue = (option) =>
  option && typeof option === 'object' ? option.value : option

// Settings that belong together sit side by side, stacking on narrow screens.
const ROW = { xs: 'column', md: 'row' }

// The member types an audience can put in its group, each with its own rules.
export const memberTypes = [
  { value: 'users', label: 'Users' },
  { value: 'devices', label: 'Devices' },
  { value: 'groups', label: 'Groups' },
]
const newRule = () => ({ match: 'all', conditions: [{ type: 'property' }] })
const toOptions = (names) =>
  (names ?? []).map((name) => ({ label: name, value: name }))
const fromOptions = (options) =>
  (options ?? []).map(optionValue).filter((name) => `${name ?? ''}`.trim())

export const groupTypeOptions = [
  { label: 'Security group', value: 'security' },
  {
    label: 'Mail-enabled security group',
    value: 'mailEnabledSecurity',
  },
]

export const audienceFormDefaults = {
  include: { users: true, devices: false, groups: false },
  rules: { users: newRule(), devices: newRule(), groups: newRule() },
  groupType: groupTypeOptions[0],
  roleAssignable: false,
  removeMembers: true,
  adoptExisting: false,
  recreateIfMissing: true,
  limitRemovals: false,
  maxRemovalPercent: 20,
  allowEmptyGroup: true,
  alwaysInclude: [],
  ownerList: [],
  ownerRulesOn: false,
  ownerRules: newRule(),
}

// A saved audience, or a preset to start from, as form values.
export const audienceToFormValues = (audience, properties, audiences) => ({
  ...audienceFormDefaults,
  GUID: audience.GUID,
  name: audience.name,
  description: audience.description,
  groupType:
    groupTypeOptions.find((o) => o.value === audience.groupType) ??
    groupTypeOptions[0],
  roleAssignable: audience.roleAssignable === true,
  removeMembers: audience.removeMembers !== false,
  adoptExisting: audience.adoptExisting === true,
  recreateIfMissing: audience.recreateIfMissing !== false,
  limitRemovals: audience.maxRemovalPercent != null,
  maxRemovalPercent: audience.maxRemovalPercent ?? 20,
  allowEmptyGroup: audience.allowEmptyGroup !== false,
  alwaysInclude: toOptions(audience.alwaysInclude),
  ownerList: toOptions(audience.ownerList),
  ownerRulesOn: Boolean(audience.ownerRules),
  ownerRules: audience.ownerRules
    ? audienceRuleToForm(audience.ownerRules, properties, audiences)
    : newRule(),
  include: Object.fromEntries(
    memberTypes.map((t) => [t.value, Boolean(audience.rules?.[t.value])])
  ),
  rules: Object.fromEntries(
    memberTypes.map((t) => [
      t.value,
      audience.rules?.[t.value]
        ? audienceRuleToForm(audience.rules[t.value], properties, audiences)
        : audienceFormDefaults.rules[t.value],
    ])
  ),
})

const ruleProperties = (node) =>
  node?.conditions
    ? node.conditions.flatMap(ruleProperties)
    : node?.property
      ? [node.property]
      : []

// The licences a preset's properties need, shown next to it so presets that work in any tenant stand out.
export const presetLicences = (preset, properties) => [
  ...new Set(
    Object.values(preset.rules ?? {})
      .flatMap(ruleProperties)
      .map((name) => properties.find((p) => p.name === name)?.licence)
      .filter(Boolean)
  ),
]

// Mail-enabled and role-assignable groups only hold users; always-included users count as a users section.
const onlyUsers = (include, pinned) =>
  (include?.users === true || pinned) && !include?.devices && !include?.groups

const userProperties = (properties) =>
  properties.filter((p) => (p.objectTypes ?? ['users']).includes('users'))

// The AddAudienceTemplate request body for the form's values.
export const audienceFormToBody = (values, properties) => {
  const alwaysInclude = fromOptions(values.alwaysInclude)
  const usersOnly = onlyUsers(values.include, alwaysInclude.length > 0)
  return {
    GUID: values.GUID || undefined,
    name: values.name,
    description: values.description,
    groupType: usersOnly
      ? (optionValue(values.groupType) ?? 'security')
      : 'security',
    roleAssignable:
      usersOnly &&
      optionValue(values.groupType) !== 'mailEnabledSecurity' &&
      values.roleAssignable === true,
    removeMembers: values.removeMembers !== false,
    adoptExisting: values.adoptExisting === true,
    recreateIfMissing: values.recreateIfMissing !== false,
    maxRemovalPercent: values.limitRemovals
      ? Number(values.maxRemovalPercent ?? 20)
      : null,
    allowEmptyGroup: values.allowEmptyGroup !== false,
    alwaysInclude,
    ownerList: fromOptions(values.ownerList),
    ownerRules: values.ownerRulesOn
      ? formToAudienceRule(values.ownerRules, userProperties(properties))
      : null,
    rules: Object.fromEntries(
      memberTypes
        .filter((t) => values.include?.[t.value])
        .map((t) => [
          t.value,
          formToAudienceRule(
            values.rules?.[t.value],
            properties.filter((p) =>
              (p.objectTypes ?? ['users']).includes(t.value)
            )
          ),
        ])
    ),
  }
}

export const CippAudienceForm = ({
  formControl,
  properties = [],
  audiences = [],
  audienceId,
  editing = false,
}) => {
  const groupType = useWatch({
    control: formControl.control,
    name: 'groupType',
  })
  const include = useWatch({ control: formControl.control, name: 'include' })
  const alwaysInclude = useWatch({
    control: formControl.control,
    name: 'alwaysInclude',
  })
  const ownerRulesOn = useWatch({
    control: formControl.control,
    name: 'ownerRulesOn',
  })
  const pinned = fromOptions(alwaysInclude).length > 0
  // Starting from a preset fills in the whole form, which can then be edited or saved as is.
  const preset = useWatch({ control: formControl.control, name: 'preset' })
  // Applied once when picked: the property and audience lists are new arrays on every render.
  const appliedPreset = useRef(null)
  useEffect(() => {
    const chosen = audiencePresets.find((p) => p.id === optionValue(preset))
    if (editing || !chosen || appliedPreset.current === chosen.id) return
    appliedPreset.current = chosen.id
    // Kept against the empty form's defaults so the preset counts as a change, then validated: reset alone leaves
    // the form pristine and its validity stale, and Save stays disabled.
    formControl.reset(
      { ...audienceToFormValues(chosen, properties, audiences), preset },
      { keepDefaultValues: true }
    )
    formControl.trigger()
  }, [editing, preset, properties, audiences, formControl])
  const usersOnly = onlyUsers(include, pinned)
  // Devices or groups need a plain security group: switch a mail-enabled or role-assignable choice back.
  useEffect(() => {
    if (usersOnly || editing) return
    if (optionValue(formControl.getValues('groupType')) !== 'security') {
      formControl.setValue('groupType', groupTypeOptions[0])
    }
    if (formControl.getValues('roleAssignable')) {
      formControl.setValue('roleAssignable', false)
    }
  }, [usersOnly, editing, formControl])
  const otherAudiences = audiences.filter((a) => a.GUID !== audienceId)
  const presetOptions = useMemo(
    () =>
      audiencePresets.map((p) => {
        const licences = presetLicences(p, properties)
        return {
          label: p.name,
          value: p.id,
          description: licences.length
            ? `Needs ${licences.join(', ')}`
            : 'Any tenant',
        }
      }),
    [properties]
  )
  const removeMembers = useWatch({
    control: formControl.control,
    name: 'removeMembers',
  })
  const limitRemovals = useWatch({
    control: formControl.control,
    name: 'limitRemovals',
  })
  return (
    <Stack spacing={3}>
      {!editing && (
        <Box sx={{ maxWidth: 480 }}>
          <CippFormComponent
            type="autoComplete"
            name="preset"
            label="Start from"
            helperText="Optional: fills in a common audience to edit or save as is."
            options={presetOptions}
            formControl={formControl}
            multiple={false}
            creatable={false}
            disabled={properties.length === 0}
            fullWidth
          />
        </Box>
      )}
      <Grid container spacing={2}>
        <Grid size={{ xs: 12, md: 6 }}>
          <CippFormComponent
            type="textField"
            name="name"
            label="Name"
            helperText="Also the group's name in each tenant. Cannot be changed once saved."
            formControl={formControl}
            disabled={editing}
            validators={{
              required: 'An audience needs a name',
              maxLength: { value: 256, message: 'At most 256 characters' },
            }}
            required
            fullWidth
          />
        </Grid>
        <Grid size={{ xs: 12, md: 6 }}>
          <CippFormComponent
            type="textField"
            name="description"
            label="Description"
            helperText="Also the group's description."
            formControl={formControl}
            validators={{
              maxLength: { value: 1024, message: 'At most 1,024 characters' },
            }}
            fullWidth
          />
        </Grid>
      </Grid>

      <Divider />
      <Typography variant="h6">Who is in the audience</Typography>
      {properties.length === 0 ? (
        <Alert severity="info">Loading the properties rules can use...</Alert>
      ) : (
        <Stack spacing={2}>
          {memberTypes.map((type) => (
            <Stack key={type.value} spacing={1}>
              <CippFormComponent
                type="switch"
                name={`include.${type.value}`}
                label={type.label}
                formControl={formControl}
              />
              {include?.[type.value] === true && (
                <CippAudienceRuleBuilder
                  formControl={formControl}
                  name={`rules.${type.value}`}
                  objectType={type.value}
                  properties={properties.filter((p) =>
                    (p.objectTypes ?? ['users']).includes(type.value)
                  )}
                  audiences={otherAudiences}
                />
              )}
              {type.value === 'users' && (
                <CippFormComponent
                  type="autoComplete"
                  name="alwaysInclude"
                  label="Always include these users"
                  helperText="UPNs or display names."
                  formControl={formControl}
                  multiple={true}
                  creatable={true}
                  options={[]}
                  fullWidth
                />
              )}
            </Stack>
          ))}
          {!pinned && !memberTypes.some((type) => include?.[type.value]) && (
            <Alert severity="info">
              Turn on users, devices or groups to add rules, or name users to
              always include.
            </Alert>
          )}
        </Stack>
      )}

      <Divider />
      <Typography variant="h6">Owners</Typography>
      <Stack spacing={2}>
        <CippFormComponent
          type="autoComplete"
          name="ownerList"
          label="Owners"
          helperText="UPNs or display names."
          formControl={formControl}
          validators={{
            validate: (v) =>
              (v?.length ?? 0) <= 100 || 'A group can have at most 100 owners',
          }}
          multiple={true}
          creatable={true}
          options={[]}
          fullWidth
        />
        <CippFormComponent
          type="switch"
          name="ownerRulesOn"
          label="Add owners by rule"
          formControl={formControl}
        />
        {ownerRulesOn === true && properties.length > 0 && (
          <CippAudienceRuleBuilder
            formControl={formControl}
            name="ownerRules"
            objectType="users"
            properties={userProperties(properties)}
            audiences={otherAudiences}
          />
        )}
      </Stack>

      <Divider />
      <Typography variant="h6">Group type</Typography>
      <Stack spacing={1}>
        <Stack
          direction={ROW}
          spacing={3}
          sx={{ alignItems: { md: 'center' } }}
        >
          <Box sx={{ width: { xs: '100%', md: 320 } }}>
            <CippFormComponent
              type="autoComplete"
              name="groupType"
              label="Group kind"
              options={usersOnly ? groupTypeOptions : [groupTypeOptions[0]]}
              formControl={formControl}
              multiple={false}
              creatable={false}
              disabled={editing}
              required
              fullWidth
            />
          </Box>
          {usersOnly && optionValue(groupType) !== 'mailEnabledSecurity' && (
            <CippFormComponent
              type="switch"
              name="roleAssignable"
              label="Role-assignable"
              formControl={formControl}
              disabled={editing}
            />
          )}
        </Stack>
        <Typography variant="caption" sx={{ color: 'text.secondary' }}>
          Cannot be changed after saving.
        </Typography>
      </Stack>

      <Divider />
      <Typography variant="h6">Existing groups</Typography>
      <Stack spacing={1}>
        <Stack direction={ROW} spacing={3}>
          <CippFormComponent
            type="switch"
            name="adoptExisting"
            label="Adopt an existing group with the same name"
            formControl={formControl}
          />
          <CippFormComponent
            type="switch"
            name="recreateIfMissing"
            label="Re-create the group if deleted"
            formControl={formControl}
          />
        </Stack>
      </Stack>

      <Divider />
      <Typography variant="h6">Removing members</Typography>
      <Stack spacing={1}>
        <Stack direction={ROW} spacing={3}>
          <CippFormComponent
            type="switch"
            name="removeMembers"
            label="Remove members who no longer match"
            formControl={formControl}
          />
          {removeMembers !== false && (
            <CippFormComponent
              type="switch"
              name="allowEmptyGroup"
              label="Allow emptying the group"
              formControl={formControl}
            />
          )}
        </Stack>
        {removeMembers !== false && (
          <Stack
            direction={ROW}
            spacing={3}
            sx={{ alignItems: { md: 'center' } }}
          >
            <CippFormComponent
              type="switch"
              name="limitRemovals"
              label="Limit removals per run"
              formControl={formControl}
            />
            {limitRemovals === true && (
              <Box sx={{ width: { xs: '100%', md: 220 } }}>
                <CippFormComponent
                  type="number"
                  name="maxRemovalPercent"
                  label="Max % removed per run"
                  formControl={formControl}
                  validators={{
                    required: 'Enter a percentage',
                    min: { value: 0, message: 'At least 0' },
                    max: { value: 100, message: 'At most 100' },
                  }}
                  fullWidth
                />
              </Box>
            )}
          </Stack>
        )}
      </Stack>

      <Divider />
      <CippAudiencePreview
        formControl={formControl}
        properties={properties}
        audiences={audiences}
        audienceId={audienceId}
        include={include}
        pinned={pinned}
      />
    </Stack>
  )
}

export default CippAudienceForm
