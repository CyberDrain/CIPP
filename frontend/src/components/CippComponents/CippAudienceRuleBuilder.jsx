import {
  Box,
  Button,
  IconButton,
  Paper,
  Stack,
  Tooltip,
  Typography,
} from '@mui/material'
import { Grid } from '@mui/system'
import { useEffect } from 'react'
import { useWatch } from 'react-hook-form'
import { CippIcons } from '../../utils/icon-registry'
import CippFormComponent from './CippFormComponent'
import { useM365Licenses } from '../../utils/m365-licenses-data'
import { useSettings } from '../../hooks/use-settings'
import { isMultiTenant } from '../../utils/tenant-selection'
import GDAPRoles from '../../data/GDAPRoles.json'
import {
  audienceValueOptions,
  fitConditionValue,
  fixedValueOptions,
  operatorLabel,
  operatorNeedsValue,
  operatorTakesDays,
  operatorTakesList,
} from '../../utils/audience-rule'

const roleOptions = GDAPRoles.map((role) => ({
  label: role.Name,
  value: role.ObjectId,
})).sort((a, b) => a.label.localeCompare(b.label))
const boolOptions = [
  { label: 'Yes', value: true },
  { label: 'No', value: false },
]
const matchOptions = [
  { label: 'All of these', value: 'all' },
  { label: 'Any of these', value: 'any' },
]
const optionValue = (option) =>
  option && typeof option === 'object' ? option.value : option

const removeAt = (formControl, path, index) => {
  const items = formControl.getValues(path) ?? []
  formControl.setValue(
    path,
    items.filter((_, i) => i !== index),
    { shouldDirty: true }
  )
}

const REQUIRED_VALUE = { required: 'Enter a value' }

const ConditionValue = ({
  formControl,
  path,
  property,
  operator,
  audiences,
}) => {
  const { currentTenant } = useSettings()
  // Licence and service plan options fill in once the licence list has loaded.
  useM365Licenses()
  const tenant =
    currentTenant && !isMultiTenant(currentTenant) ? currentTenant : undefined
  if (!property || !operator || !operatorNeedsValue(operator)) return null
  const name = `${path}.value`
  if (operatorTakesDays(operator)) {
    return (
      <CippFormComponent
        type="number"
        name={name}
        validators={REQUIRED_VALUE}
        label="Days"
        formControl={formControl}
        required
        fullWidth
      />
    )
  }
  if (property.picker === 'roles') {
    return (
      <CippFormComponent
        type="autoComplete"
        name={name}
        validators={REQUIRED_VALUE}
        label="Admin roles"
        options={roleOptions}
        formControl={formControl}
        multiple
        creatable={false}
        fullWidth
      />
    )
  }
  if (property.picker === 'groups') {
    return (
      <CippFormComponent
        type="autoComplete"
        name={name}
        validators={REQUIRED_VALUE}
        label="Groups or audiences (or type a name, id or %variable%)"
        options={audienceValueOptions(audiences)}
        formControl={formControl}
        multiple
        creatable
        required
        fullWidth
        mergeOptions={Boolean(tenant)}
        api={
          tenant
            ? {
                // The selected tenant's group names, searched as you type: tenants can have thousands.
                url: '/api/ListAudiencePropertyValues',
                data: { property: property.name },
                labelField: (o) =>
                  o.count > 1 ? `${o.value} (${o.count} groups)` : o.value,
                valueField: 'value',
                queryKey: `ListAudiencePropertyValues-${property.name}`,
                tenantFilter: tenant,
                manualSearch: true,
                minSearchLength: 1,
              }
            : undefined
        }
      />
    )
  }
  const multiple = operatorTakesList(operator, property.kind)
  const fixedOptions = fixedValueOptions(property)
  if (fixedOptions) {
    return (
      <CippFormComponent
        type="autoComplete"
        name={name}
        validators={REQUIRED_VALUE}
        label={multiple ? 'Values' : 'Value'}
        options={fixedOptions}
        formControl={formControl}
        multiple={multiple}
        creatable={false}
        required
        fullWidth
      />
    )
  }
  if (property.suggest) {
    const api = {
      url: '/api/ListAudiencePropertyValues',
      data: { property: property.name },
      labelField: (o) => `${o.value} (${o.count})`,
      valueField: 'value',
      queryKey: `ListAudiencePropertyValues-${property.name}`,
      tenantFilter: tenant,
    }
    return (
      <CippFormComponent
        type="autoComplete"
        name={name}
        validators={REQUIRED_VALUE}
        label={
          tenant
            ? `${multiple ? 'Values' : 'Value'} (pick or type)`
            : `${multiple ? 'Values' : 'Value'} (select a tenant for suggestions)`
        }
        formControl={formControl}
        multiple={multiple}
        creatable
        required
        fullWidth
        api={tenant ? api : undefined}
        options={tenant ? undefined : []}
      />
    )
  }
  if (property.kind === 'bool') {
    return (
      <CippFormComponent
        type="autoComplete"
        name={name}
        validators={REQUIRED_VALUE}
        label="Value"
        options={boolOptions}
        formControl={formControl}
        multiple={false}
        creatable={false}
        required
        fullWidth
      />
    )
  }
  if (operatorTakesList(operator, property.kind)) {
    return (
      <CippFormComponent
        type="autoComplete"
        name={name}
        validators={REQUIRED_VALUE}
        label="Values (type and press enter)"
        options={[]}
        formControl={formControl}
        multiple
        creatable
        fullWidth
      />
    )
  }
  return (
    <CippFormComponent
      type="textField"
      name={name}
      validators={REQUIRED_VALUE}
      label="Value"
      formControl={formControl}
      required
      fullWidth
    />
  )
}

const MATCH_SUBJECT = { users: 'Users', devices: 'Devices', groups: 'Groups' }

// Only users own groups.
const OWNER_OPERATORS = ['ownerOf', 'notOwnerOf']

const PropertyCondition = ({
  formControl,
  path,
  properties,
  audiences,
  objectType,
  onRemove,
}) => {
  const selected = useWatch({
    control: formControl.control,
    name: `${path}.property`,
  })
  const operator = useWatch({
    control: formControl.control,
    name: `${path}.operator`,
  })
  const value = useWatch({
    control: formControl.control,
    name: `${path}.value`,
  })
  const property = properties.find((p) => p.name === optionValue(selected))
  // A new property may not support the chosen operator, and a new operator may take another shape of value.
  const supported =
    !optionValue(operator) ||
    ((property?.operators ?? []).includes(optionValue(operator)) &&
      (objectType === 'users' ||
        !OWNER_OPERATORS.includes(optionValue(operator))))
  const fitted = fitConditionValue(value, optionValue(operator), property?.kind)
  useEffect(() => {
    if (!property) return
    if (!supported) {
      formControl.setValue(`${path}.operator`, null)
      formControl.setValue(`${path}.value`, null)
    } else if (fitted !== value) {
      formControl.setValue(`${path}.value`, fitted)
    }
  }, [property, supported, fitted, value, formControl, path])
  const operatorOptions = (property?.operators ?? [])
    .filter((op) => objectType === 'users' || !OWNER_OPERATORS.includes(op))
    .map((op) => ({
      label: operatorLabel(op, property.kind),
      value: op,
    }))
  return (
    <Grid container spacing={1} sx={{ alignItems: 'center', width: '100%' }}>
      <Grid size={{ xs: 12, md: 4 }}>
        <CippFormComponent
          type="autoComplete"
          name={`${path}.property`}
          label="Property"
          validators={{ required: 'Pick a property' }}
          options={properties.map((p) => ({
            label: `${p.category}: ${p.label}`,
            value: p.name,
          }))}
          formControl={formControl}
          multiple={false}
          creatable={false}
          required
          fullWidth
        />
      </Grid>
      <Grid size={{ xs: 12, md: 3 }}>
        {property && (
          <CippFormComponent
            type="autoComplete"
            name={`${path}.operator`}
            label="Condition"
            validators={{ required: 'Pick a condition' }}
            options={operatorOptions}
            formControl={formControl}
            multiple={false}
            creatable={false}
            required
            fullWidth
          />
        )}
      </Grid>
      <Grid size={{ xs: 12, md: 4 }}>
        {supported && fitted === value && (
          <ConditionValue
            formControl={formControl}
            path={path}
            property={property}
            operator={optionValue(operator)}
            audiences={audiences}
          />
        )}
      </Grid>
      <Grid
        size={{ xs: 12, md: 1 }}
        sx={{ display: 'flex', alignItems: 'center' }}
      >
        <Tooltip title="Remove condition">
          <IconButton color="error" size="small" onClick={onRemove}>
            <CippIcons.Delete />
          </IconButton>
        </Tooltip>
      </Grid>
      {property?.licence && (
        <Grid size={12}>
          <Typography variant="caption" sx={{ color: 'text.secondary' }}>
            Needs {property.licence}.
          </Typography>
        </Grid>
      )}
    </Grid>
  )
}

const RuleGroup = ({
  formControl,
  path,
  properties,
  audiences,
  objectType,
  onRemove,
  depth = 0,
}) => {
  const conditions =
    useWatch({ control: formControl.control, name: `${path}.conditions` }) ?? []
  const add = (condition) =>
    formControl.setValue(
      `${path}.conditions`,
      [...(formControl.getValues(`${path}.conditions`) ?? []), condition],
      { shouldDirty: true }
    )
  return (
    <Paper
      variant="outlined"
      sx={{
        p: 2,
        width: '100%',
        bgcolor: depth % 2 ? 'action.hover' : 'background.paper',
      }}
    >
      <Stack
        direction="row"
        spacing={2}
        useFlexGap
        sx={{ alignItems: 'center', mb: 1, flexWrap: 'wrap' }}
      >
        <Box sx={{ minWidth: 220 }}>
          <CippFormComponent
            type="select"
            name={`${path}.match`}
            label={`${MATCH_SUBJECT[objectType] ?? 'Users'} must match`}
            options={matchOptions}
            formControl={formControl}
          />
        </Box>
        {onRemove && (
          <Tooltip title="Remove group">
            <IconButton color="error" size="small" onClick={onRemove}>
              <CippIcons.Delete />
            </IconButton>
          </Tooltip>
        )}
      </Stack>
      <Stack spacing={1.5}>
        {conditions.length === 0 && (
          <Typography variant="body2" sx={{ color: 'text.secondary' }}>
            Add at least one condition.
          </Typography>
        )}
        {conditions.map((condition, index) => {
          const childPath = `${path}.conditions.${index}`
          const remove = () =>
            removeAt(formControl, `${path}.conditions`, index)
          if (condition?.type === 'group') {
            return (
              <RuleGroup
                key={index}
                formControl={formControl}
                path={childPath}
                properties={properties}
                audiences={audiences}
                objectType={objectType}
                onRemove={remove}
                depth={depth + 1}
              />
            )
          }
          return (
            <PropertyCondition
              key={index}
              formControl={formControl}
              path={childPath}
              properties={properties}
              audiences={audiences}
              objectType={objectType}
              onRemove={remove}
            />
          )
        })}
      </Stack>
      <Stack direction="row" spacing={1} useFlexGap sx={{ mt: 2, flexWrap: 'wrap' }}>
        <Button
          size="small"
          variant="outlined"
          startIcon={<CippIcons.Add />}
          onClick={() => add({ type: 'property' })}
        >
          Add condition
        </Button>
        <Button
          size="small"
          variant="outlined"
          startIcon={<CippIcons.Add />}
          onClick={() =>
            add({
              type: 'group',
              match: 'any',
              conditions: [{ type: 'property' }],
            })
          }
        >
          Add group of conditions
        </Button>
      </Stack>
    </Paper>
  )
}

// Builds an audience rule: nested groups of property conditions; a group condition can name other audiences.
export const CippAudienceRuleBuilder = ({
  formControl,
  name = 'rule',
  properties = [],
  audiences = [],
  objectType = 'users',
}) => (
  <Stack spacing={2} sx={{ width: '100%' }}>
    <RuleGroup
      formControl={formControl}
      path={name}
      properties={properties}
      audiences={audiences}
      objectType={objectType}
    />
  </Stack>
)

export default CippAudienceRuleBuilder
