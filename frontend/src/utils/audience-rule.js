// Converts between the audience rule builder's form state and the rule the API stores
// (Invoke-CIPPAudienceEvaluation). Form conditions carry a type ('property', 'audience' or 'group');
// pickers hold { label, value } options.

import countryList from '../data/countryList.json'
import languageList from '../data/languageList.json'
import { getM365Licenses } from './m365-licenses-data'

export const AUDIENCE_OPERATOR_LABELS = {
  eq: 'equals',
  ne: 'does not equal',
  in: 'is one of',
  notIn: 'is not one of',
  startsWith: 'starts with',
  notStartsWith: 'does not start with',
  contains: 'contains',
  notContains: 'does not contain',
  exists: 'has a value',
  notExists: 'has no value',
  olderThan: 'more than ... days ago',
  newerThan: 'within the last ... days',
  containsAny: 'includes any of',
  containsNone: 'includes none of',
  containsAll: 'includes all of',
  isEmpty: 'has none',
  notEmpty: 'has at least one',
}

export const GROUP_OPERATOR_LABELS = {
  in: 'is a member of',
  notIn: 'is not a member of',
  inAll: 'is a member of all of',
  directIn: 'is a direct member of',
  ownerOf: 'is an owner of',
  notOwnerOf: 'is not an owner of',
}

const LIST_OPERATORS = [
  'in',
  'notIn',
  'containsAny',
  'containsNone',
  'containsAll',
]
const NO_VALUE_OPERATORS = ['exists', 'notExists', 'isEmpty', 'notEmpty']
const DAY_OPERATORS = ['olderThan', 'newerThan']

export const countryOptions = countryList
  .map((c) => ({ label: `${c.Name} (${c.Code})`, value: c.Code }))
  .sort((a, b) => a.label.localeCompare(b.label))
export const languageOptions = languageList
  .map((l) => ({
    label: `${l.language} (${l['Geographic area']}) - ${l.tag}`,
    value: l.tag,
  }))
  .sort((a, b) => a.label.localeCompare(b.label))

// Every licence and service plan, as the tenant groups editor lists them, by the id Graph assigns. Built once the
// licence list has loaded; a name two ids share gets its code added.
let licenceSource = null
let licencePickers = { licenses: [], servicePlans: [] }
const idOptions = (rows, id, name, code) => {
  const byId = new Map()
  for (const row of rows) {
    if (row[id] && row[name]) byId.set(row[id].toLowerCase(), row)
  }
  const named = {}
  for (const row of byId.values())
    named[row[name]] = (named[row[name]] ?? 0) + 1
  return [...byId]
    .map(([value, row]) => ({
      label: named[row[name]] > 1 ? `${row[name]} (${row[code]})` : row[name],
      value,
    }))
    .sort((a, b) => a.label.localeCompare(b.label))
}
const licenceOptions = () => {
  const rows = getM365Licenses()
  if (rows.length && rows !== licenceSource) {
    licenceSource = rows
    licencePickers = {
      licenses: idOptions(rows, 'GUID', 'Product_Display_Name', 'String_Id'),
      servicePlans: idOptions(
        rows,
        'Service_Plan_Id',
        'Service_Plans_Included_Friendly_Names',
        'Service_Plan_Name'
      ),
    }
  }
  return licencePickers
}

// The options a property's value is picked from when it has a fixed set.
export const fixedValueOptions = (property) =>
  property?.values ??
  {
    countries: countryOptions,
    languages: languageOptions,
    ...(['licenses', 'servicePlans'].includes(property?.picker)
      ? licenceOptions()
      : {}),
  }[property?.picker]

// A group condition's value can also be another audience, stored as 'audience:<guid>'.
export const audienceValueOptions = (audiences) =>
  (audiences ?? []).map((a) => ({
    label: `Audience: ${a.name}`,
    value: `audience:${a.GUID}`,
  }))

const optionValue = (option) =>
  option && typeof option === 'object' ? option.value : option

export const operatorLabel = (operator, kind) =>
  (kind === 'group'
    ? GROUP_OPERATOR_LABELS[operator]
    : AUDIENCE_OPERATOR_LABELS[operator]) ?? operator

export const operatorNeedsValue = (operator) =>
  !NO_VALUE_OPERATORS.includes(operator)
export const operatorTakesList = (operator, kind) =>
  kind === 'group' || LIST_OPERATORS.includes(operator)
export const operatorTakesDays = (operator) => DAY_OPERATORS.includes(operator)

// A condition's value fitted to what its operator takes, so switching the property or operator never hands a list
// input a single value (or the reverse). Returns the same value when it already fits.
export const fitConditionValue = (value, operator, kind) => {
  if (!operator || !operatorNeedsValue(operator)) return value
  const empty = value === undefined || value === null || value === ''
  if (operatorTakesDays(operator)) {
    return empty || Number.isFinite(Number(optionValue(value))) ? value : null
  }
  if (operatorTakesList(operator, kind)) {
    if (Array.isArray(value)) return value
    return empty ? [] : [value]
  }
  if (Array.isArray(value)) return value[0] ?? null
  if (kind === 'bool' && !empty && typeof optionValue(value) !== 'boolean') {
    const text = `${optionValue(value)}`.toLowerCase()
    return text === 'true' || text === 'false' ? value : null
  }
  return value
}

const conditionToRule = (condition, properties) => {
  if (!condition) return null
  if (condition.type === 'group') {
    const group = {
      match: optionValue(condition.match) === 'any' ? 'any' : 'all',
      conditions: (condition.conditions ?? [])
        .map((c) => conditionToRule(c, properties))
        .filter(Boolean),
    }
    return group
  }
  const property = optionValue(condition.property)
  const operator = optionValue(condition.operator)
  const kind = properties?.find((p) => p.name === property)?.kind
  const rule = { property, operator }
  if (operatorTakesDays(operator)) {
    rule.value = `P${Number(condition.value ?? 0)}D`
  } else if (operatorTakesList(operator, kind)) {
    rule.value = (
      Array.isArray(condition.value) ? condition.value : [condition.value]
    )
      .map(optionValue)
      .filter((v) => v !== undefined && v !== null && `${v}` !== '')
  } else if (operatorNeedsValue(operator)) {
    const value = optionValue(condition.value)
    rule.value =
      kind === 'bool'
        ? value === true || `${value}`.toLowerCase() === 'true'
        : value
  }
  return rule
}

// Form state -> the rule saved on the audience template.
export const formToAudienceRule = (form, properties) => {
  const rule = {
    match: optionValue(form?.match) === 'any' ? 'any' : 'all',
    conditions: (form?.conditions ?? [])
      .map((c) => conditionToRule(c, properties))
      .filter(Boolean),
  }
  return rule
}

// A stored value as the option its picker shows, labelled from the property's fixed values or audiences.
const valueOption = (property, value, audiences) => ({
  label:
    (property?.kind === 'group'
      ? audienceValueOptions(audiences)
      : fixedValueOptions(property)
    )?.find((o) => o.value === value)?.label ?? `${value}`,
  value,
})

const ruleToCondition = (node, properties, audiences) => {
  if (Array.isArray(node?.conditions)) {
    return {
      type: 'group',
      match: node.match === 'any' ? 'any' : 'all',
      conditions: node.conditions.map((c) =>
        ruleToCondition(c, properties, audiences)
      ),
    }
  }
  const property = properties?.find((p) => p.name === node?.property)
  const kind = property?.kind
  let value = node?.value
  if (operatorTakesDays(node?.operator)) {
    value = Number(`${value ?? ''}`.match(/^P(\d+)D$/i)?.[1] ?? 0)
  } else if (operatorTakesList(node?.operator, kind)) {
    value = (Array.isArray(value) ? value : [value])
      .filter((v) => v !== undefined)
      .map((v) => valueOption(property, v, audiences))
  } else if (kind === 'bool') {
    // As the Yes/No option: a bare false fails the picker's required check.
    const yes = value === true || `${value}`.toLowerCase() === 'true'
    value = { label: yes ? 'Yes' : 'No', value: yes }
  } else if (
    value !== undefined &&
    (property?.values || property?.suggest || property?.picker)
  ) {
    value = valueOption(property, value, audiences)
  }
  return {
    type: 'property',
    property: {
      label: property?.label ?? node?.property,
      value: node?.property,
    },
    operator: {
      label: operatorLabel(node?.operator, kind),
      value: node?.operator,
    },
    value,
  }
}

// A stored rule condition in plain words, with values shown by their labels: "Department equals Sales".
export const describeCondition = (node, properties, audiences) => {
  if (Array.isArray(node?.conditions)) {
    const parts = node.conditions.map((c) =>
      describeCondition(c, properties, audiences)
    )
    return `(${parts.join(node.match === 'any' ? ' or ' : ' and ')})`
  }
  const property = properties?.find((p) => p.name === node?.property)
  const kind = property?.kind
  const label = property?.label ?? node?.property
  const operator = operatorLabel(node?.operator, kind)
  if (operatorTakesDays(node?.operator)) {
    const days = `${node?.value ?? ''}`.match(/^P(\d+)D$/i)?.[1] ?? node?.value
    return `${label} ${operator.replace('...', days)}`
  }
  if (!operatorNeedsValue(node?.operator)) return `${label} ${operator}`
  const values = (Array.isArray(node?.value) ? node.value : [node?.value]).map(
    (v) =>
      kind === 'bool'
        ? v === true || `${v}`.toLowerCase() === 'true'
          ? 'Yes'
          : 'No'
        : valueOption(property, v, audiences).label
  )
  return `${label} ${operator} ${values.join(', ')}`
}

// A saved rule -> form state for editing.
export const audienceRuleToForm = (rule, properties, audiences) => ({
  match: rule?.match === 'any' ? 'any' : 'all',
  conditions: (rule?.conditions ?? []).map((c) =>
    ruleToCondition(c, properties, audiences)
  ),
})
